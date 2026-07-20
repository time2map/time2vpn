// ObjC++ bridge: Qt desktop → NETunnelProviderManager (macOS).
//
// Build: compile as Objective-C++ (.mm) and link NetworkExtension.framework.
// Called from Qt (e.g. QPushButton "Start VPN") via the C API below.
//
// Phase 1: thin wrappers. Next session: wire to a Start/Stop button in Qt UI.

#pragma once

#ifdef __cplusplus
extern "C" {
#endif

/// Install/enable VPN config and start the Packet Tunnel. Returns 0 on success.
/// err_msg receives a UTF-8 message when non-NULL (caller frees with free()).
int scepter_ne_start(char **err_msg);

/// Stop the Packet Tunnel. Returns 0 on success.
int scepter_ne_stop(char **err_msg);

/// Write sing-box JSON into the App Group as active-config.json.
/// Returns 0 on success.
int scepter_ne_write_active_config(const char *json_utf8, char **err_msg);

#ifdef __cplusplus
}
#endif
