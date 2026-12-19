import QuickLookThumbnailing
import SceneKit

final class ThumbnailProvider: QLThumbnailProvider {
    override func provideThumbnail(for request: QLFileThumbnailRequest,
                                   _ handler: @escaping (QLThumbnailReply?, Error?) -> Void) {
        do {
            let model = try SpatialScene(url: request.fileURL, purpose: .thumbnail)
            let size = min(request.maximumSize.width, request.maximumSize.height)
            let points = CGSize(width: size, height: size)
            let pixels = min(1024, max(1, ceil(size * request.scale)))
            let renderer = SCNRenderer(device: nil, options: nil)
            renderer.scene = model.scene
            renderer.pointOfView = model.camera
            let snapshot = renderer.snapshot(atTime: 0, with: CGSize(width: pixels, height: pixels),
                                             antialiasingMode: .multisampling2X)
            guard let image = snapshot.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                throw MeshError.malformed
            }
            handler(QLThumbnailReply(contextSize: points) { context in
                context.draw(image, in: CGRect(origin: .zero, size: points))
                return true
            }, nil)
        } catch { handler(nil, error) }
    }
}
