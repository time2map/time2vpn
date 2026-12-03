import Foundation
import NetworkExtension

/// Точка входа системного расширения.
///
/// App extension загружается как бандл и `main` ему не нужен. Системное
/// расширение — отдельный процесс, который запускает система, поэтому нужен:
///   `NEProvider.startSystemExtensionMode()` + `dispatchMain()`.
/// Без этого линковка падает на `_main, referenced from <initial-undefines>`.
autoreleasepool {
    NEProvider.startSystemExtensionMode()
    dispatchMain()
}
