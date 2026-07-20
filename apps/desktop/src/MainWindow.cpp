#include "MainWindow.h"

#include <QHBoxLayout>
#include <QLabel>
#include <QMessageBox>
#include <QPushButton>
#include <QVBoxLayout>
#include <QWidget>

#include <cstdlib>

#if defined(SCEPTER_HAS_NE_BRIDGE)
#include "ScepterNEBridge.h"
#endif

MainWindow::MainWindow(QWidget *parent) : QMainWindow(parent) {
  setWindowTitle(QStringLiteral("Time2VPN"));
  resize(420, 160);

  auto *central = new QWidget(this);
  auto *layout = new QVBoxLayout(central);

  status_label_ = new QLabel(QStringLiteral("VPN: idle (Qt UI stub)"), central);
  status_label_->setWordWrap(true);

  auto *row = new QHBoxLayout();
  start_button_ = new QPushButton(QStringLiteral("Start VPN"), central);
  stop_button_ = new QPushButton(QStringLiteral("Stop VPN"), central);
  row->addWidget(start_button_);
  row->addWidget(stop_button_);

  layout->addWidget(status_label_);
  layout->addLayout(row);
  layout->addStretch(1);

  setCentralWidget(central);

  connect(start_button_, &QPushButton::clicked, this, &MainWindow::onStartVpn);
  connect(stop_button_, &QPushButton::clicked, this, &MainWindow::onStopVpn);
}

void MainWindow::setStatus(const QString &text) {
  status_label_->setText(text);
}

void MainWindow::onStartVpn() {
#if defined(SCEPTER_HAS_NE_BRIDGE)
  char *err = nullptr;
  // Placeholder config; real UI will generate sing-box JSON from profiles.
  const char *stub_json = R"({"log":{"level":"info"},"inbounds":[],"outbounds":[{"type":"direct","tag":"direct"}]})";
  if (scepter_ne_write_active_config(stub_json, &err) != 0) {
    const QString msg = err ? QString::fromUtf8(err) : QStringLiteral("write_active_config failed");
    free(err);
    setStatus(QStringLiteral("Config write failed"));
    QMessageBox::warning(this, QStringLiteral("Time2VPN"), msg);
    return;
  }
  if (scepter_ne_start(&err) != 0) {
    const QString msg = err ? QString::fromUtf8(err) : QStringLiteral("start failed");
    free(err);
    setStatus(QStringLiteral("Start failed — needs signed NE host + Team ID"));
    QMessageBox::warning(this, QStringLiteral("Time2VPN"), msg);
    return;
  }
  setStatus(QStringLiteral("VPN: start requested via NETunnelProviderManager"));
#else
  setStatus(QStringLiteral("NE bridge not compiled (non-macOS or disabled)"));
  QMessageBox::information(
      this, QStringLiteral("Time2VPN"),
      QStringLiteral("ScepterNEBridge is macOS-only. Windows/Linux will use privileged helpers later."));
#endif
}

void MainWindow::onStopVpn() {
#if defined(SCEPTER_HAS_NE_BRIDGE)
  char *err = nullptr;
  if (scepter_ne_stop(&err) != 0) {
    const QString msg = err ? QString::fromUtf8(err) : QStringLiteral("stop failed");
    free(err);
    setStatus(QStringLiteral("Stop failed"));
    QMessageBox::warning(this, QStringLiteral("Time2VPN"), msg);
    return;
  }
  setStatus(QStringLiteral("VPN: stop requested"));
#else
  setStatus(QStringLiteral("NE bridge not compiled"));
#endif
}
