#include <STEPControl_Reader.hxx>
#include <BRepMesh_IncrementalMesh.hxx>
#include <BRep_Tool.hxx>
#include <TopExp_Explorer.hxx>
#include <TopoDS.hxx>
#include <sstream>
#include <mutex>
#include <vector>

// Synchronous batches of unindexed XYZ triples. A false return cancels import.
using Emit = bool (*)(void *, const float *, int);
extern "C" int orbit_step_v1(const char *data, size_t size, void *context, Emit emit) noexcept {
    try {
        static std::mutex lock;
        std::lock_guard<std::mutex> guard(lock);
        if (!emit(context, nullptr, 0)) return 2;
        std::istringstream stream(std::string(data, size));
        STEPControl_Reader reader;
        if (reader.ReadStream("model.step", stream) != IFSelect_RetDone) return 1;
        if (!emit(context, nullptr, 0)) return 2;
        if (!reader.TransferRoots()) return 1;
        auto shape = reader.OneShape();
        if (shape.IsNull()) return 1;
        if (!emit(context, nullptr, 0)) return 2;
        BRepMesh_IncrementalMesh mesh(shape, 0.001, true, 0.35, false);
        if (!mesh.IsDone()) return 1;
        std::vector<float> batch;
        for (TopExp_Explorer it(shape, TopAbs_FACE); it.More(); it.Next()) {
            auto face = TopoDS::Face(it.Current());
            TopLoc_Location loc;
            auto triangles = BRep_Tool::Triangulation(face, loc);
            if (triangles.IsNull()) return 1;
            const auto transform = loc.Transformation();
            for (int i = 1; i <= triangles->NbTriangles(); ++i) {
                int a, b, c;
                triangles->Triangle(i).Get(a,b,c);
                if ((face.Orientation() == TopAbs_REVERSED) != transform.IsNegative())
                    std::swap(b,c);
                for (int index : {a,b,c}) {
                    auto p = triangles->Node(index).Transformed(transform);
                    batch.insert(batch.end(), {float(p.X()), float(p.Y()), float(p.Z())});
                }
                if (batch.size() == 4096 * 9) {
                    if (!emit(context, batch.data(), 4096)) return 2;
                    batch.clear();
                }
            }
        }
        return emit(context, batch.data(), int(batch.size()/9)) ? 0 : 2;
    } catch (const std::bad_alloc &) { return 3; }
      catch (...) { return 1; }
}
