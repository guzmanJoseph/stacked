import UserNotifications
import UIKit
import Capacitor

class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }

        window = UIWindow(windowScene: windowScene)
        window?.rootViewController = StackedController()
        window?.makeKeyAndVisible()

        connectionOptions.userActivities.forEach(receive)
        SceneDelegateProxy.shared.scene(scene, willConnectTo: session, options: connectionOptions)
    }

    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        SceneDelegateProxy.shared.scene(scene, openURLContexts: URLContexts)
    }

    func scene(_ scene: UIScene, continue userActivity: NSUserActivity) {
        receive(userActivity)
        SceneDelegateProxy.shared.scene(scene, continue: userActivity)
    }

    private func receive(_ activity: NSUserActivity) {
        guard let url = activity.webpageURL, url.scheme == "https",
              url.host == "stacked-poker.vercel.app" else { return }
        SocialPlugin.pendingURL = url.absoluteString
        (window?.rootViewController as? StackedController)?.social.notifyListeners("incoming", data: [:])
    }
}

import ContactsUI
import Vision
import EventKitUI

final class StackedController: CAPBridgeViewController {
    let social = SocialPlugin()
    override func capacitorDidLoad() {
        bridge?.registerPluginInstance(social)
    }
}

@objc(SocialPlugin)
final class SocialPlugin: CAPPlugin, CAPBridgedPlugin, CNContactPickerDelegate,
    UIImagePickerControllerDelegate, UINavigationControllerDelegate, EKEventEditViewDelegate {
    let identifier = "SocialPlugin"
    let jsName = "StackedSocial"
    let pluginMethods = ["pending", "contact", "scan", "share", "qr", "calendar","notifications","celebrate"].compactMap {
        CAPPluginMethod(name: $0, returnType: CAPPluginReturnPromise)
    }
    static var pendingURL: String?
    private var request: CAPPluginCall?

    static var notificationRequest: CAPPluginCall?

    @objc func celebrate(_ call: CAPPluginCall) {
        DispatchQueue.main.async {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            call.resolve()
        }
    }

    @objc func notifications(_ call: CAPPluginCall) {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { granted, error in
            DispatchQueue.main.async {
                guard granted, error == nil else {
                    call.reject("Push disabled. Your inbox still works.")
                    return
                }
                Self.notificationRequest = call
                UIApplication.shared.registerForRemoteNotifications()
            }
        }
    }

    @objc func pending(_ call: CAPPluginCall) {
        DispatchQueue.main.async {
            let url = Self.pendingURL ?? ""
            Self.pendingURL = nil
            call.resolve(["url": url])
        }
    }

    @objc func contact(_ call: CAPPluginCall) {
        DispatchQueue.main.async {
            let picker = CNContactPickerViewController()
            picker.displayedPropertyKeys = [CNContactEmailAddressesKey]
            picker.predicateForEnablingContact = NSPredicate(format: "emailAddresses.@count > 0")
            picker.predicateForSelectionOfContact = NSPredicate(value: false)
            picker.predicateForSelectionOfProperty = NSPredicate(format: "key == 'emailAddresses'")
            picker.delegate = self
            self.request = call
            self.bridge?.viewController?.present(picker, animated: true)
        }
    }

    func contactPicker(_ picker: CNContactPickerViewController, didSelect property: CNContactProperty) {
        defer { request = nil }
        guard property.key == CNContactEmailAddressesKey, let email = property.value as? String else {
            request?.reject("Select an email address.")
            return
        }
        request?.resolve(["email": email])
    }

    func contactPickerDidCancel(_ picker: CNContactPickerViewController) {
        request?.resolve()
        request = nil
    }

    @objc func qr(_ call: CAPPluginCall) {
        guard let url = call.getString("url"), let filter = CIFilter(name: "CIQRCodeGenerator") else {
            call.reject("Cannot create code")
            return
        }
        filter.setValue(Data(url.utf8), forKey: "inputMessage")
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)),
              let cg = CIContext().createCGImage(output, from: output.extent),
              let png = UIImage(cgImage: cg).pngData() else {
            call.reject("Cannot render code")
            return
        }
        call.resolve(["image": "data:image/png;base64," + png.base64EncodedString()])
    }

    @objc func scan(_ call: CAPPluginCall) {
        DispatchQueue.main.async {
            guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
                call.reject("Camera unavailable")
                return
            }
            let picker = UIImagePickerController()
            picker.sourceType = .camera
            picker.delegate = self
            self.request = call
            self.bridge?.viewController?.present(picker, animated: true)
        }
    }

    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
        picker.dismiss(animated: true)
        request?.resolve()
        request = nil
    }

    func imagePickerController(_ picker: UIImagePickerController,
        didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
        picker.dismiss(animated: true)
        defer { request = nil }
        let detection = VNDetectBarcodesRequest()
        detection.symbologies = [.qr]
        if let image = (info[.originalImage] as? UIImage)?.cgImage {
            try? VNImageRequestHandler(cgImage: image, options: [:]).perform([detection])
        }
        guard let url = detection.results?.first?.payloadStringValue else {
            request?.reject("No QR code found")
            return
        }
        request?.resolve(["url": url])
    }

    @objc func share(_ call: CAPPluginCall) {
        DispatchQueue.main.async {
            guard let url = URL(string: call.getString("url") ?? ""),
                  let view = self.bridge?.viewController else {
                call.reject("Share unavailable")
                return
            }
            let sheet = UIActivityViewController(activityItems: [call.getString("text") ?? "", url], applicationActivities: nil)
            sheet.popoverPresentationController?.sourceView = view.view
            sheet.popoverPresentationController?.sourceRect = view.view.bounds
            view.present(sheet, animated: true)
            call.resolve()
        }
    }

    @objc func calendar(_ call: CAPPluginCall) {
        DispatchQueue.main.async {
            let store = EKEventStore()
            let event = EKEvent(eventStore: store)
            event.title = call.getString("title")
            event.startDate = Date(timeIntervalSince1970: call.getDouble("start") ?? 0)
            event.endDate = Date(timeIntervalSince1970: call.getDouble("end") ?? 0)
            let editor = EKEventEditViewController()
            editor.eventStore = store
            editor.event = event
            editor.editViewDelegate = self
            self.bridge?.viewController?.present(editor, animated: true)
            call.resolve()
        }
    }

    func eventEditViewController(_ controller: EKEventEditViewController, didCompleteWith action: EKEventEditViewAction) {
        controller.dismiss(animated: true)
    }
}
