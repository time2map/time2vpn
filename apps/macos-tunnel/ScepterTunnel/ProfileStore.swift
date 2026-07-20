import Foundation

/// Stub profile/group model mirroring Throne's groups → profiles layout.
/// Replace with SQLite later; IDs stay stable for Start/Stop selection.
struct VPNGroup: Identifiable, Equatable {
  let id: Int
  var name: String
  var profileIDs: [Int]
}

struct VPNProfile: Identifiable, Equatable {
  let id: Int
  var name: String
  var type: String
  var address: String
  var latencyMs: Int? // nil = untested
  var traffic: String
}

final class ProfileStore {
  static let shared = ProfileStore()

  private(set) var groups: [VPNGroup]
  private(set) var profiles: [Int: VPNProfile]
  var selectedGroupID: Int
  var selectedProfileID: Int?

  private init() {
    let profiles: [VPNProfile] = [
      VPNProfile(id: 1, name: "HK-01 · Edge", type: "VLESS", address: "hk01.example.com:443", latencyMs: 42, traffic: "—"),
      VPNProfile(id: 2, name: "JP-02 · Metro", type: "Trojan", address: "jp02.example.com:443", latencyMs: 68, traffic: "—"),
      VPNProfile(id: 3, name: "SG-03 · Relay", type: "SS", address: "sg03.example.com:8388", latencyMs: nil, traffic: "—"),
      VPNProfile(id: 4, name: "US-West · Direct", type: "VMess", address: "usw.example.com:443", latencyMs: 155, traffic: "—"),
      VPNProfile(id: 5, name: "EU-Central", type: "VLESS", address: "euc.example.com:443", latencyMs: 91, traffic: "—"),
      VPNProfile(id: 6, name: "Backup · Chain", type: "Hysteria2", address: "bak.example.com:8443", latencyMs: nil, traffic: "—"),
    ]
    self.profiles = Dictionary(uniqueKeysWithValues: profiles.map { ($0.id, $0) })
    self.groups = [
      VPNGroup(id: 1, name: "Default", profileIDs: [1, 2, 3]),
      VPNGroup(id: 2, name: "Subscriptions", profileIDs: [4, 5, 6]),
    ]
    self.selectedGroupID = 1
    self.selectedProfileID = 1
  }

  var selectedGroup: VPNGroup? {
    groups.first { $0.id == selectedGroupID }
  }

  var selectedProfile: VPNProfile? {
    guard let id = selectedProfileID else { return nil }
    return profiles[id]
  }

  func profiles(inGroup id: Int) -> [VPNProfile] {
    guard let group = groups.first(where: { $0.id == id }) else { return [] }
    return group.profileIDs.compactMap { profiles[$0] }
  }

  func selectGroup(_ id: Int) {
    selectedGroupID = id
    let list = profiles(inGroup: id)
    if let current = selectedProfileID, list.contains(where: { $0.id == current }) {
      return
    }
    selectedProfileID = list.first?.id
  }

  func selectProfile(_ id: Int) {
    selectedProfileID = id
  }
}
