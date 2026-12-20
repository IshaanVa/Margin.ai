import Cocoa
import ScreenCaptureKit

// System picker grants one explicit target when blanket capture isn't available.
final class Sharing: NSObject, SCContentSharingPickerObserver {
    static let shared = Sharing()
    @MainActor private var completion: ((Result<SCContentFilter,Error>)->Void)?

    @MainActor func select(_ mode:String, then:@escaping (Result<SCContentFilter,Error>)->Void) {
        guard completion == nil else {
            then(.failure(failure("Finish the open macOS picker first.")))
            return
        }
        completion = then
        let picker = SCContentSharingPicker.shared
        var config = SCContentSharingPickerConfiguration()
        config.allowedPickerModes = mode == "screen" ? [.singleDisplay] : [.singleWindow]
        config.excludedBundleIDs = [Bundle.main.bundleIdentifier!]
        config.allowsChangingSelectedContent = false
        picker.defaultConfiguration = config
        picker.add(self)
        picker.isActive = true
        picker.present(using: mode == "screen" ? .display : .window)
    }

    private func finish(_ result:Result<SCContentFilter,Error>) {
        Task { @MainActor in
            let picker = SCContentSharingPicker.shared
            picker.remove(self)
            picker.isActive = false
            let callback = completion
            completion = nil
            callback?(result)
        }
    }
    func contentSharingPicker(_ picker:SCContentSharingPicker, didCancelFor stream:SCStream?) {
        finish(.failure(failure("Selection cancelled.")))
    }
    func contentSharingPicker(_ picker:SCContentSharingPicker, didUpdateWith filter:SCContentFilter, for stream:SCStream?) {
        finish(.success(filter))
    }
    func contentSharingPickerStartDidFailWithError(_ error:Error) { finish(.failure(error)) }
}
