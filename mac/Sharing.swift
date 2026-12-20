import Cocoa
import ScreenCaptureKit

// Keep each presentation's observer separate so a late callback cannot complete a later request.
final class Sharing: NSObject {
    static let shared = Sharing()
    @MainActor private var pending: Selection?

    @MainActor var isPicking: Bool { pending != nil }

    @MainActor func select(_ mode:String, then:@escaping (Result<CGImage,Error>)->Void) {
        guard pending == nil else {
            then(.failure(failure("Finish the open macOS picker first.")))
            return
        }
        guard mode == "screen" || mode == "window" else {
            then(.failure(failure("Unknown sharing mode.")))
            return
        }
        let picker = SCContentSharingPicker.shared
        var config = SCContentSharingPickerConfiguration()
        config.allowedPickerModes = mode == "screen" ? [.singleDisplay] : [.singleWindow]
        if let bundleID = Bundle.main.bundleIdentifier { config.excludedBundleIDs = [bundleID] }
        config.allowsChangingSelectedContent = false
        picker.defaultConfiguration = config
        let selection = Selection { [weak self] selection, result in
            guard let self, self.pending === selection, !selection.finished else { return }
            selection.finished = true
            picker.remove(selection)
            // Consume the scoped filter while this picker session is active. Never
            // enumerate other windows or retain a live source for a later question.
            Task { @MainActor in
                let image: Result<CGImage,Error>
                do { image = .success(try await captureSource(result.get())) }
                catch { image = .failure(error) }
                picker.isActive = false
                self.pending = nil
                then(image)
            }
        }
        pending = selection
        picker.add(selection)
        picker.isActive = true
        picker.present(using: mode == "screen" ? .display : .window)
    }
}

private final class Selection: NSObject, SCContentSharingPickerObserver {
    @MainActor var finished = false
    private let finish: @MainActor (Selection, Result<SCContentFilter,Error>)->Void
    init(finish:@escaping @MainActor (Selection, Result<SCContentFilter,Error>)->Void) {
        self.finish = finish
    }
    func contentSharingPicker(_ picker:SCContentSharingPicker, didCancelFor stream:SCStream?) {
        guard stream == nil else { return }
        Task { @MainActor in finish(self, .failure(failure("Selection cancelled."))) }
    }
    func contentSharingPicker(_ picker:SCContentSharingPicker, didUpdateWith filter:SCContentFilter, for stream:SCStream?) {
        guard stream == nil else { return }
        Task { @MainActor in finish(self, .success(filter)) }
    }
    func contentSharingPickerStartDidFailWithError(_ error:Error) {
        let denied = (error as NSError).code == SCStreamError.Code.userDeclined.rawValue
        Task { @MainActor in finish(self, .failure(denied ? ContextError.permission : error)) }
    }
}
