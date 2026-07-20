#pragma once

#include <QMainWindow>

class QLabel;
class QPushButton;

/// Minimal Time2VPN shell: Start/Stop VPN via ScepterNEBridge on macOS.
/// Next: port Throne profile list / route UI patterns into this window.
class MainWindow final : public QMainWindow {
  Q_OBJECT

 public:
  explicit MainWindow(QWidget *parent = nullptr);

 private slots:
  void onStartVpn();
  void onStopVpn();

 private:
  void setStatus(const QString &text);

  QLabel *status_label_ = nullptr;
  QPushButton *start_button_ = nullptr;
  QPushButton *stop_button_ = nullptr;
};
