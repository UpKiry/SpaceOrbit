// Assimp is confined to memory input. Callbacks borrow data only until they return.
#include <assimp/Importer.hpp>
#include <assimp/IOSystem.hpp>
#include <assimp/scene.h>
#include <assimp/postprocess.h>
#include <assimp/material.h>
#include <algorithm>
#include <cmath>
#include <cstring>
#include <limits>
#include <vector>
#include <unordered_map>
#include <string>

namespace {
class NoFiles final : public Assimp::IOSystem {
public:
    bool Exists(const char *) const override { return false; }
    char getOsSeparator() const override { return '/'; }
    Assimp::IOStream *Open(const char *, const char *) override { return nullptr; }
    void Close(Assimp::IOStream *) override {}
};
using Node = void (*)(void *, int, int, const float *);
using Mesh = void (*)(void *, int, const float *, const float *, const float *, unsigned,
                      const unsigned *, unsigned, const float *, const unsigned char *, unsigned);
using Animation = void (*)(void *, int, const float *, unsigned, float);
using Skin = void (*)(void *, const int *, const float *, unsigned, const unsigned short *, const float *, unsigned);
void matrixValues(const aiMatrix4x4 &m, float *out) {
    const float values[] = {m.a1,m.b1,m.c1,m.d1,m.a2,m.b2,m.c2,m.d2,
                            m.a3,m.b3,m.c3,m.d3,m.a4,m.b4,m.c4,m.d4};
    std::copy(values, values + 16, out);
}
template<class K, class V, class Interpolate>
V sample(const K *keys, unsigned count, double time, V fallback, Interpolate interpolate) {
    if (!count) return fallback;
    if (time <= keys[0].mTime) return keys[0].mValue;
    unsigned lo = 0, hi = count - 1;
    while (lo + 1 < hi) {
        unsigned mid = lo + (hi - lo) / 2;
        if (keys[mid].mTime <= time) lo = mid; else hi = mid;
    }
    if (time >= keys[hi].mTime) return keys[hi].mValue;
    double span = keys[hi].mTime - keys[lo].mTime;
    return interpolate(keys[lo].mValue, keys[hi].mValue,
                       float(span > 0 ? (time - keys[lo].mTime) / span : 0));
}
struct Sink {
    void *context;
    Node node;
    Mesh mesh;
    const aiScene *scene;
    Animation animation;
    Skin skin;
    std::unordered_map<std::string, int> names;
    std::unordered_map<std::string, const aiNodeAnim *> channels;
    unsigned animationSamples = 0;
    unsigned nodes = 0, vertices = 0, triangles = 0;
    int status = 0;
    unsigned indexNames(const aiNode *n, unsigned index, unsigned depth) {
        if (!n || depth > 256 || index >= 100000) { status = 3; return index; }
        names.emplace(n->mName.C_Str(), int(index++));
        for (unsigned i = 0; i < n->mNumChildren && !status; ++i)
            index = indexNames(n->mChildren[i], index, depth + 1);
        return index;
    }
    void visit(const aiNode *n, int parent, unsigned depth) {
        if (status) return;
        if (!n || depth > 256 || nodes >= 100000) { status = 3; return; }
        int id = int(nodes++);
        const auto &m = n->mTransformation;
        float matrix[] = {m.a1,m.b1,m.c1,m.d1,m.a2,m.b2,m.c2,m.d2,
                          m.a3,m.b3,m.c3,m.d3,m.a4,m.b4,m.c4,m.d4};
        for (float v : matrix) if (!std::isfinite(v)) { status = 1; return; }
        node(context, id, parent, matrix);
        if (animation && scene->mNumAnimations && scene->mAnimations[0]) {
            const aiAnimation *clip = scene->mAnimations[0];
            auto found = channels.find(n->mName.C_Str());
            if (found != channels.end()) {
                const aiNodeAnim *channel = found->second;
                double rate = clip->mTicksPerSecond > 0 ? clip->mTicksPerSecond : 25;
                double duration = clip->mDuration / rate;
                if (std::isfinite(duration) && duration > 0 && duration <= 120) {
                unsigned frames = unsigned(std::ceil(duration * 24)) + 1;
                if (frames > 200000 - animationSamples) { status = 3; return; }
                animationSamples += frames;
                std::vector<float> matrices(frames * 16);
                aiVector3D scale, position;
                aiQuaternion rotation;
                n->mTransformation.Decompose(scale, rotation, position);
                auto vectorLerp = [](const aiVector3D &a, const aiVector3D &b, float t) {
                    return a + (b - a) * t;
                };
                auto rotationLerp = [](const aiQuaternion &a, const aiQuaternion &b, float t) {
                    aiQuaternion q;
                    aiQuaternion::Interpolate(q, a, b, t);
                    return q.Normalize();
                };
                for (unsigned f = 0; f < frames; ++f) {
                    double time = clip->mDuration * f / (frames - 1);
                    auto s = sample(channel->mScalingKeys, channel->mNumScalingKeys, time, scale, vectorLerp);
                    auto p = sample(channel->mPositionKeys, channel->mNumPositionKeys, time, position, vectorLerp);
                    auto r = sample(channel->mRotationKeys, channel->mNumRotationKeys, time, rotation, rotationLerp);
                    aiMatrix4x4 transform(s, r, p);
                    matrixValues(transform, matrices.data() + f * 16);
                }
                animation(context, id, matrices.data(), frames, float(duration));
                }
            }
        }
        for (unsigned k = 0; k < n->mNumMeshes; ++k) {
            unsigned index = n->mMeshes[k];
            if (index >= scene->mNumMeshes) { status = 1; return; }
            const aiMesh *a = scene->mMeshes[index];
            if (!a || !a->mVertices || a->mNumVertices > 3000000 - vertices ||
                a->mNumFaces > 1000000 - triangles) { status = 3; return; }
            vertices += a->mNumVertices;
            triangles += a->mNumFaces;
            std::vector<float> p, normal, uv;
            std::vector<unsigned> indices;
            p.reserve(a->mNumVertices * 3);
            if (a->HasNormals()) normal.reserve(a->mNumVertices * 3);
            if (a->HasTextureCoords(0)) uv.reserve(a->mNumVertices * 2);
            for (unsigned i = 0; i < a->mNumVertices; ++i) {
                const auto &v = a->mVertices[i];
                if (!std::isfinite(v.x) || !std::isfinite(v.y) || !std::isfinite(v.z)) { status = 1; return; }
                p.insert(p.end(), {v.x,v.y,v.z});
                if (a->HasNormals()) {
                    const auto &q = a->mNormals[i];
                    normal.insert(normal.end(), {q.x,q.y,q.z});
                }
                if (a->HasTextureCoords(0)) {
                    const auto &q = a->mTextureCoords[0][i];
                    uv.insert(uv.end(), {q.x, 1.0f-q.y});
                }
            }
            for (unsigned i = 0; i < a->mNumFaces; ++i) {
                const auto &f = a->mFaces[i];
                if (f.mNumIndices != 3) continue;
                for (unsigned j = 0; j < 3; ++j) {
                    if (f.mIndices[j] >= a->mNumVertices) { status = 1; return; }
                    indices.push_back(f.mIndices[j]);
                }
            }
            if (indices.empty()) continue;
            float color[] = {0,0,0,0};
            const unsigned char *texture = nullptr;
            unsigned textureSize = 0;
            if (a->mMaterialIndex < scene->mNumMaterials) {
                const aiMaterial *mat = scene->mMaterials[a->mMaterialIndex];
                aiColor4D c;
                if (AI_SUCCESS == aiGetMaterialColor(mat, AI_MATKEY_COLOR_DIFFUSE, &c)) {
                    color[0] = c.r; color[1] = c.g; color[2] = c.b; color[3] = c.a;
                }
                aiString name;
                if (AI_SUCCESS == mat->GetTexture(aiTextureType_DIFFUSE, 0, &name)) {
                    const aiTexture *t = scene->GetEmbeddedTexture(name.C_Str());
                    if (t && t->mHeight == 0 && t->mWidth <= 16 * 1024 * 1024) {
                        texture = reinterpret_cast<const unsigned char *>(t->pcData);
                        textureSize = t->mWidth;
                    }
                }
            }
            mesh(context, id, p.data(), normal.empty() ? nullptr : normal.data(),
                 uv.empty() ? nullptr : uv.data(), a->mNumVertices, indices.data(),
                 unsigned(indices.size()), color, texture, textureSize);
            if (skin && a->HasBones() && a->mNumBones <= 65535) {
                std::vector<int> boneNodes;
                std::vector<float> transforms;
                std::vector<unsigned short> boneIndices(a->mNumVertices * 4, 0);
                std::vector<float> weights(a->mNumVertices * 4, 0);
                for (unsigned b = 0; b < a->mNumBones; ++b) {
                    const aiBone *bone = a->mBones[b];
                    auto found = names.find(bone->mName.C_Str());
                    if (found == names.end()) { status = 1; return; }
                    boneNodes.push_back(found->second);
                    size_t start = transforms.size();
                    transforms.resize(start + 16);
                    matrixValues(bone->mOffsetMatrix, transforms.data() + start);
                    for (unsigned w = 0; w < bone->mNumWeights; ++w) {
                        unsigned v = bone->mWeights[w].mVertexId;
                        float weight = bone->mWeights[w].mWeight;
                        if (v >= a->mNumVertices || !std::isfinite(weight) || weight <= 0) continue;
                        unsigned slot = v * 4;
                        for (unsigned j = 1; j < 4; ++j)
                            if (weights[slot + j] < weights[slot]) slot = v * 4 + j;
                        if (weight > weights[slot]) {
                            weights[slot] = weight;
                            boneIndices[slot] = (unsigned short)b;
                        }
                    }
                }
                for (unsigned v = 0; v < a->mNumVertices; ++v) {
                    float *w = weights.data() + v * 4;
                    float sum = w[0] + w[1] + w[2] + w[3];
                    if (sum > 0) for (unsigned j = 0; j < 4; ++j) w[j] /= sum;
                }
                skin(context, boneNodes.data(), transforms.data(), unsigned(boneNodes.size()),
                     boneIndices.data(), weights.data(), a->mNumVertices);
            }
        }
        for (unsigned i = 0; i < n->mNumChildren; ++i) visit(n->mChildren[i], id, depth + 1);
    }
};
}
extern "C" int orbit_scene_read(const void *data, size_t size, const char *format,
                                  void *context, Node node, Mesh mesh, Animation animation, Skin skin) {
    if (!data || !size || !format || !node || !mesh) return 1;
    if (std::strcmp(format,"fbx") && std::strcmp(format,"dae") && std::strcmp(format,"3ds")) return 4;
    try {
        Assimp::Importer importer;
        importer.SetIOHandler(new NoFiles());
        const aiScene *scene = importer.ReadFileFromMemory(data, size,
            aiProcess_Triangulate | aiProcess_GenSmoothNormals | aiProcess_ValidateDataStructure,
            format);
        if (!scene || !scene->mRootNode) return 1;
        Sink sink{context, node, mesh, scene, animation, skin};
        sink.indexNames(scene->mRootNode, 0, 0);
        if (animation && scene->mNumAnimations && scene->mAnimations[0]) {
            const aiAnimation *clip = scene->mAnimations[0];
            for (unsigned i = 0; i < clip->mNumChannels; ++i) {
                const aiNodeAnim *channel = clip->mChannels[i];
                sink.channels.emplace(channel->mNodeName.C_Str(), channel);
            }
        }
        sink.visit(scene->mRootNode, -1, 0);
        return sink.status ? sink.status : (sink.triangles ? 0 : 1);
    } catch (...) { return 1; }
}
