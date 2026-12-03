import Foundation
import os.log
import SystemExtensions

/// Активация сетевого системного расширения.
///
/// Системное расширение (в отличие от app extension) не запускается само:
/// приложение обязано попросить систему его установить через
/// `OSSystemExtensionRequest`. Первый раз macOS показывает пользователю
/// запрос в «Настройки → Конфиденциальность и безопасность» → «Разрешить».
final class SystemExtensionActivator: NSObject, OSSystemExtensionRequestDelegate {
    static let shared = SystemExtensionActivator()

    private let log = Logger(subsystem: "com.time2map.vpn", category: "SystemExtension")
    private var pending: ((Error?) -> Void)?
    private var inFlight = false

    /// Просит систему установить/обновить расширение. Колбэк вызывается один раз.
    func activate(extensionID: String, completion: @escaping (Error?) -> Void) {
        if inFlight {
            completion(nil)   // уже запрошено — второй запрос не нужен
            return
        }
        inFlight = true
        pending = completion

        let request = OSSystemExtensionRequest.activationRequest(
            forExtensionWithIdentifier: extensionID,
            queue: .main
        )
        request.delegate = self
        log.info("activation requested for \(extensionID, privacy: .public)")
        OSSystemExtensionManager.shared.submitRequest(request)
    }

    private func finish(_ error: Error?) {
        let cb = pending
        pending = nil
        inFlight = false
        cb?(error)
    }

    // MARK: - OSSystemExtensionRequestDelegate

    func request(
        _ request: OSSystemExtensionRequest,
        actionForReplacingExtension existing: OSSystemExtensionProperties,
        withExtension ext: OSSystemExtensionProperties
    ) -> OSSystemExtensionRequest.ReplacementAction {
        // Обновляем расширение при каждом обновлении приложения.
        .replace
    }

    func requestNeedsUserApproval(_ request: OSSystemExtensionRequest) {
        log.notice("system extension requires user approval in System Settings")
        SharedTunnelLog.append("system extension: waiting for user approval "
            + "(System Settings → Privacy & Security)")
        // Не завершаем: ждём, пока пользователь нажмёт «Разрешить».
    }

    func request(_ request: OSSystemExtensionRequest, didFailWithError error: Error) {
        log.error("activation failed: \(error.localizedDescription, privacy: .public)")
        SharedTunnelLog.append("system extension: activation failed — \(error.localizedDescription)")
        finish(error)
    }

    func request(_ request: OSSystemExtensionRequest, didFinishWithResult result: OSSystemExtensionRequest.Result) {
        switch result {
        case .completed:
            log.info("activation completed")
            SharedTunnelLog.append("system extension: installed")
            finish(nil)
        case .willCompleteAfterReboot:
            // Это не успех: расширение появится только после перезагрузки.
            // Возвращаем ошибку, чтобы приложение не пыталось стартовать туннель
            // и не уходило в цикл connect/disconnect.
            log.notice("activation completes after reboot")
            SharedTunnelLog.append("system extension: will finish installing after a restart — please restart the Mac")
            finish(NSError(domain: "com.time2map.vpn", code: 2, userInfo: [
                NSLocalizedDescriptionKey: "The system extension will finish installing after a restart of the Mac."
            ]))
        @unknown default:
            finish(nil)
        }
    }
}
