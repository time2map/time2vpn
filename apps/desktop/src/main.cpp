// Time2VPN desktop entry — Qt6 Widgets shell.
// macOS VPN data plane stays in apps/macos-tunnel Packet Tunnel Provider;
// this process only drives NETunnelProviderManager via ScepterNEBridge.

#include "MainWindow.h"

#include <QApplication>

int main(int argc, char *argv[]) {
  QApplication app(argc, argv);
  QApplication::setApplicationName(QStringLiteral("Time2VPN"));
  QApplication::setOrganizationName(QStringLiteral("time2map"));

  MainWindow window;
  window.show();
  window.raise();
  window.activateWindow();
  return app.exec();
}
