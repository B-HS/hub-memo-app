#if os(iOS)
    import MemoKit
    import SwiftUI
    import UniformTypeIdentifiers

    /// Takes a photo or a film with the camera of the system.
    struct CameraPicker: UIViewControllerRepresentable {
        /// Whether what was taken also goes to the photos of the user.
        let keepsCopy: Bool
        /// Gets the file, or nothing when the user has given up.
        let onEnd: (URL?) -> Void

        static var isThere: Bool { UIImagePickerController.isSourceTypeAvailable(.camera) }

        func makeCoordinator() -> Coordinator { Coordinator(keepsCopy: keepsCopy, onEnd: onEnd) }

        func makeUIViewController(context: Context) -> UIImagePickerController {
            let picker = UIImagePickerController()
            picker.sourceType = .camera
            picker.mediaTypes = [UTType.image.identifier, UTType.movie.identifier]
            picker.videoQuality = .typeHigh
            picker.delegate = context.coordinator
            return picker
        }

        func updateUIViewController(_ picker: UIImagePickerController, context: Context) {}

        final class Coordinator: NSObject, @preconcurrency UIImagePickerControllerDelegate, UINavigationControllerDelegate {
            private let keepsCopy: Bool
            private let onEnd: (URL?) -> Void

            init(keepsCopy: Bool, onEnd: @escaping (URL?) -> Void) { (self.keepsCopy, self.onEnd) = (keepsCopy, onEnd) }

            func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
                if let film = info[.mediaURL] as? URL {
                    if keepsCopy, UIVideoAtPathIsCompatibleWithSavedPhotosAlbum(film.path) { UISaveVideoAtPathToSavedPhotosAlbum(film.path, nil, nil, nil) }
                    return onEnd(PickedMedia.copy(film, nil, .movie))
                }
                guard let photo = info[.originalImage] as? UIImage else { return onEnd(nil) }
                if keepsCopy { UIImageWriteToSavedPhotosAlbum(photo, nil, nil, nil) }
                let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).jpg")
                do {
                    try photo.jpegData(compressionQuality: 0.9)?.write(to: url)
                    onEnd(url)
                } catch {
                    Log.error("찍은 사진을 두지 못했다", error)
                    onEnd(nil)
                }
            }

            func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { onEnd(nil) }
        }
    }
#endif
