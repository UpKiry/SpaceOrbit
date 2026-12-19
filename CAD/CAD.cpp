// SpaceOrbit CAD bridge: STEP (with XCAF colors), IGES and BREP.
// Emits unindexed XYZ triangles plus one sRGB RGBA byte quadruple per triangle.
// Alpha 0 means "no color" (use the viewer default), 255 means an assigned color.

#include <STEPCAFControl_Reader.hxx>
#include <IGESControl_Reader.hxx>
#include <BRepTools.hxx>
#include <BRep_Builder.hxx>
#include <BRepMesh_IncrementalMesh.hxx>
#include <BRep_Tool.hxx>
#include <TopExp_Explorer.hxx>
#include <TopoDS.hxx>
#include <TopoDS_Face.hxx>
#include <TopLoc_Location.hxx>
#include <Poly_Triangulation.hxx>
#include <XCAFApp_Application.hxx>
#include <TDocStd_Document.hxx>
#include <XCAFDoc_DocumentTool.hxx>
#include <XCAFDoc_ShapeTool.hxx>
#include <XCAFDoc_ColorTool.hxx>
#include <TDF_LabelSequence.hxx>
#include <Quantity_Color.hxx>
#include <Quantity_ColorRGBA.hxx>
#include <algorithm>
#include <cmath>
#include <mutex>
#include <sstream>
#include <string>
#include <unordered_map>
#include <vector>

namespace {

// Synchronous batches. A false return cancels import. An empty call is the handshake.
using Emit = bool (*)(void *, const float *, const unsigned char *, int);

constexpr int kBatchTriangles = 4096;

struct Style {
    bool set = false;
    float r = 0.0f;
    float g = 0.0f;
    float b = 0.0f;
};

Style colorFrom(const Quantity_ColorRGBA &value) {
    double r = 0.0, g = 0.0, b = 0.0;
    value.GetRGB().Values(r, g, b, Quantity_TOC_sRGB);
    auto channel = [](double component) {
        return float(std::min(1.0, std::max(0.0, component)));
    };
    Style style;
    style.set = true;
    style.r = channel(r);
    style.g = channel(g);
    style.b = channel(b);
    return style;
}

// Surface color of a label: generic colors apply to surfaces, Surf overrides them.
bool applyLabelColor(const Handle(XCAFDoc_ColorTool) &tool, const TDF_Label &label, Style &style) {
    bool found = false;
    Quantity_ColorRGBA value;
    if (tool->GetColor(label, XCAFDoc_ColorGen, value)) { style = colorFrom(value); found = true; }
    if (tool->GetColor(label, XCAFDoc_ColorSurf, value)) { style = colorFrom(value); found = true; }
    return found;
}

class Sink {
public:
    Sink(void *context, Emit emit) : context_(context), emit_(emit) {}

    bool ready() { return emit_(context_, nullptr, nullptr, 0); }

    bool add(const gp_Pnt &a, const gp_Pnt &b, const gp_Pnt &c, const Style &style) {
        positions_.insert(positions_.end(), {float(a.X()), float(a.Y()), float(a.Z()),
                                             float(b.X()), float(b.Y()), float(b.Z()),
                                             float(c.X()), float(c.Y()), float(c.Z())});
        auto byte = [](float channel) { return (unsigned char)std::lround(channel * 255.0f); };
        const unsigned char rgba[4] = {byte(style.r), byte(style.g), byte(style.b),
                                       (unsigned char)(style.set ? 255 : 0)};
        colors_.insert(colors_.end(), rgba, rgba + 4);
        ++triangles_;
        if (triangles_ == kBatchTriangles) return flush();
        return true;
    }

    // Always sends a final (possibly empty) batch; an empty call is also a cancellation check.
    bool finish() { return flush(); }

private:
    bool flush() {
        const bool ok = emit_(context_, positions_.data(), colors_.data(), triangles_);
        positions_.clear();
        colors_.clear();
        triangles_ = 0;
        return ok;
    }

    void *context_;
    Emit emit_;
    std::vector<float> positions_;
    std::vector<unsigned char> colors_;
    int triangles_ = 0;
};

using FaceStyleMap = std::unordered_map<const TopoDS_TShape *, Style>;

// Colors attached to sub-shape labels (faces, shells, solids) of one part definition.
FaceStyleMap collectFaceStyles(const Handle(XCAFDoc_ColorTool) &colors, const TDF_Label &definition) {
    FaceStyleMap result;
    TDF_LabelSequence labels;
    XCAFDoc_ShapeTool::GetSubShapes(definition, labels);

    auto addFaces = [&result](const TopoDS_Shape &shape, const Style &style) {
        for (TopExp_Explorer it(shape, TopAbs_FACE); it.More(); it.Next())
            result.emplace(it.Current().TShape().get(), style);
    };

    // Broader sub-shapes first; colors set on a face label override them.
    for (int pass = 0; pass < 2; ++pass) {
        for (int i = 1; i <= labels.Length(); ++i) {
            const TDF_Label sub = labels.Value(i);
            TopoDS_Shape shape;
            if (!XCAFDoc_ShapeTool::GetShape(sub, shape) || shape.IsNull()) continue;
            const bool isFace = shape.ShapeType() == TopAbs_FACE;
            if (isFace != (pass == 1)) continue;
            Style style;
            if (!applyLabelColor(colors, sub, style)) continue;
            if (isFace) result[shape.TShape().get()] = style;
            else addFaces(shape, style);
        }
    }
    return result;
}

// Appends the triangles of one located shape. Returns 0, 1 (error) or 2 (cancelled).
int emitShape(const TopoDS_Shape &shape, const FaceStyleMap &faceStyles, const Style &inherited, Sink &sink) {
    for (TopExp_Explorer it(shape, TopAbs_FACE); it.More(); it.Next()) {
        const TopoDS_Face face = TopoDS::Face(it.Current());
        TopLoc_Location location;
        const Handle(Poly_Triangulation) mesh = BRep_Tool::Triangulation(face, location);
        if (mesh.IsNull()) return 1;
        Style style = inherited;
        const auto found = faceStyles.find(face.TShape().get());
        if (found != faceStyles.end()) style = found->second;
        const gp_Trsf transform = location.Transformation();
        const bool flip = (face.Orientation() == TopAbs_REVERSED) != transform.IsNegative();
        for (int i = 1; i <= mesh->NbTriangles(); ++i) {
            int a, b, c;
            mesh->Triangle(i).Get(a, b, c);
            if (flip) std::swap(b, c);
            const gp_Pnt pa = mesh->Node(a).Transformed(transform);
            const gp_Pnt pb = mesh->Node(b).Transformed(transform);
            const gp_Pnt pc = mesh->Node(c).Transformed(transform);
            if (!sink.add(pa, pb, pc, style)) return 2;
        }
    }
    return 0;
}

int visitLabel(const TDF_Label &label, const TopLoc_Location &parent, const Style &inherited,
               const Handle(XCAFDoc_ColorTool) &colors, Sink &sink) {
    TDF_Label referred;
    const bool isReference = XCAFDoc_ShapeTool::GetReferredShape(label, referred);
    const TDF_Label definition = isReference ? referred : label;

    Style style = inherited;
    if (isReference) applyLabelColor(colors, referred, style);  // part / prototype color
    applyLabelColor(colors, label, style);                       // instance color overrides it

    TopoDS_Shape shape;
    if (!XCAFDoc_ShapeTool::GetShape(label, shape) || shape.IsNull()) return 0;
    shape.Move(parent);

    if (XCAFDoc_ShapeTool::IsAssembly(definition)) {
        TDF_LabelSequence components;
        if (XCAFDoc_ShapeTool::GetComponents(definition, components)) {
            for (int i = 1; i <= components.Length(); ++i) {
                const int status = visitLabel(components.Value(i), shape.Location(), style, colors, sink);
                if (status != 0) return status;
            }
        }
        return 0;
    }

    const FaceStyleMap faceStyles = collectFaceStyles(colors, definition);
    return emitShape(shape, faceStyles, style, sink);
}

struct DocumentScope {
    Handle(TDocStd_Document) document;
    ~DocumentScope() {
        if (document.IsNull()) return;
        try { XCAFApp_Application::GetApplication()->Close(document); }
        catch (...) {}
    }
};

int readSTEP(const char *data, size_t size, void *context, Emit emit) {
    if (!emit(context, nullptr, nullptr, 0)) return 2;

    DocumentScope scope;
    XCAFApp_Application::GetApplication()->NewDocument("MDTV-XCAF", scope.document);
    if (scope.document.IsNull()) return 1;

    STEPCAFControl_Reader reader;
    reader.SetColorMode(true);
    reader.SetSHUOMode(true);
    reader.SetNameMode(false);
    reader.SetLayerMode(false);
    reader.SetPropsMode(false);
    reader.SetMetaMode(false);
    reader.SetProductMetaMode(false);
    reader.SetGDTMode(false);
    reader.SetMatMode(false);
    reader.SetViewMode(false);

    std::istringstream stream(std::string(data, size));
    if (reader.ReadStream("model.step", stream) != IFSelect_RetDone) return 1;
    if (!emit(context, nullptr, nullptr, 0)) return 2;
    if (!reader.Transfer(scope.document)) return 1;

    const Handle(XCAFDoc_ShapeTool) shapes = XCAFDoc_DocumentTool::ShapeTool(scope.document->Main());
    const Handle(XCAFDoc_ColorTool) colors = XCAFDoc_DocumentTool::ColorTool(scope.document->Main());
    if (shapes.IsNull() || colors.IsNull()) return 1;
    const TopoDS_Shape shape = shapes->GetOneShape();
    if (shape.IsNull()) return 1;
    if (!emit(context, nullptr, nullptr, 0)) return 2;

    BRepMesh_IncrementalMesh mesh(shape, 0.001, true, 0.35, false);
    if (!mesh.IsDone()) return 1;

    Sink sink(context, emit);
    TDF_LabelSequence roots;
    shapes->GetFreeShapes(roots);
    for (int i = 1; i <= roots.Length(); ++i) {
        const int status = visitLabel(roots.Value(i), TopLoc_Location(), Style{}, colors, sink);
        if (status != 0) return status;
    }
    return sink.finish() ? 0 : 2;
}

int readLegacy(int format, const char *data, size_t size, void *context, Emit emit) {
    if (!emit(context, nullptr, nullptr, 0)) return 2;
    std::istringstream stream(std::string(data, size));
    TopoDS_Shape shape;
    if (format == 3) {
        BRep_Builder builder;
        BRepTools::Read(shape, stream, builder);
    } else {
        IGESControl_Reader reader;
        // OCCT 7.9 IGES needs a path. Swift passes a private temporary copy.
        if (reader.ReadFile(std::string(data, size).c_str()) != IFSelect_RetDone) return 1;
        if (!emit(context, nullptr, nullptr, 0)) return 2;
        if (!reader.TransferRoots()) return 1;
        shape = reader.OneShape();
    }
    if (shape.IsNull()) return 1;
    if (!emit(context, nullptr, nullptr, 0)) return 2;

    BRepMesh_IncrementalMesh mesh(shape, 0.001, true, 0.35, false);
    if (!mesh.IsDone()) return 1;
    Sink sink(context, emit);
    const FaceStyleMap noStyles;
    const int status = emitShape(shape, noStyles, Style{}, sink);
    if (status != 0) return status;
    return sink.finish() ? 0 : 2;
}

}  // namespace

extern "C" int orbit_cad_v2(int format, const char *data, size_t size, void *context, Emit emit) noexcept {
    try {
        static std::mutex lock;
        std::lock_guard<std::mutex> guard(lock);
        if (format == 1) return readSTEP(data, size, context, emit);
        if (format == 2 || format == 3) return readLegacy(format, data, size, context, emit);
        return 1;
    } catch (const std::bad_alloc &) { return 3; }
      catch (...) { return 1; }
}
