import Foundation
import MultipeerConnectivity
import JinbanCore

/// One MCSession per remote device avoids a single session's peer-count ceiling.
/// Discovery names are hints only. All business messages are individually authenticated by WireCodec.
@MainActor final class PeerSync: NSObject {
    private let service = "jinban-sync"
    private let peer = MCPeerID(displayName: "jb-" + String(UUID().uuidString.prefix(12)))
    private var advertiser: MCNearbyServiceAdvertiser?
    private var browser: MCNearbyServiceBrowser?
    private var sessions: [MCPeerID: MCSession] = [:]
    private var storeID: UUID?
    private var member: Membership?
    private var requested: Set<MCPeerID> = []
    var onConnected: ((MCPeerID) -> Void)?
    var onData: ((Data, MCPeerID) -> Void)?
    var onDisconnected: ((MCPeerID) -> Void)?
    var onStatus: ((String) -> Void)?
    var connectedPeers: [MCPeerID] { sessions.keys.filter { sessions[$0]?.connectedPeers.contains($0) == true } }

    func start(storeID: UUID, member: Membership) {
        stop(); self.storeID = storeID; self.member = member
        if member.role == .manager {
            let advertiser = MCNearbyServiceAdvertiser(peer: peer, discoveryInfo: ["store": storeID.uuidString, "role": "manager"], serviceType: service)
            advertiser.delegate = self; self.advertiser = advertiser; advertiser.startAdvertisingPeer()
            onStatus?("等待员工设备连接")
        } else {
            let browser = MCNearbyServiceBrowser(peer: peer, serviceType: service)
            browser.delegate = self; self.browser = browser; browser.startBrowsingForPeers()
            onStatus?("正在寻找本店店长设备")
        }
    }
    func stop() {
        advertiser?.stopAdvertisingPeer(); browser?.stopBrowsingForPeers()
        advertiser = nil; browser = nil
        sessions.values.forEach { $0.disconnect() }; sessions.removeAll(); requested.removeAll()
    }
    private func session(for remote: MCPeerID) -> MCSession {
        if let existing = sessions[remote] { return existing }
        let session = MCSession(peer: peer, securityIdentity: nil, encryptionPreference: .required)
        session.delegate = self; sessions[remote] = session; return session
    }
    func send(_ data: Data, to remote: MCPeerID) throws {
        guard let session = sessions[remote], session.connectedPeers.contains(remote) else { throw BusinessError.invalid("设备连接已断开，订单保留待同步。") }
        try session.send(data, toPeers: [remote], with: .reliable)
    }
}

extension PeerSync: MCNearbyServiceAdvertiserDelegate {
    nonisolated func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didReceiveInvitationFromPeer peerID: MCPeerID, withContext context: Data?, invitationHandler: @escaping (Bool, MCSession?) -> Void) {
        Task { @MainActor in
            guard let context, let value = String(data: context, encoding: .utf8),
                  self.member?.role == .manager, value == self.storeID?.uuidString else { invitationHandler(false, nil); return }
            // Establishing a transport never authorizes data: receive handling checks the per-employee key and enrolled signing identity.
            invitationHandler(true, self.session(for: peerID))
        }
    }
    nonisolated func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didNotStartAdvertisingPeer error: Error) {
        Task { @MainActor in self.onStatus?("无法发布本店设备：请检查局域网权限。") }
    }
}
extension PeerSync: MCNearbyServiceBrowserDelegate {
    nonisolated func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID, withDiscoveryInfo info: [String: String]?) {
        Task { @MainActor in
            guard info?["store"] == self.storeID?.uuidString, info?["role"] == "manager", !self.requested.contains(peerID), let storeID = self.storeID else { return }
            self.requested.insert(peerID)
            browser.invitePeer(peerID, to: self.session(for: peerID), withContext: Data(storeID.uuidString.utf8), timeout: 15)
        }
    }
    nonisolated func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {
        Task { @MainActor in _ = self.requested.remove(peerID) }
    }
    nonisolated func browser(_ browser: MCNearbyServiceBrowser, didNotStartBrowsingForPeers error: Error) {
        Task { @MainActor in self.onStatus?("无法寻找设备：请在系统设置允许局域网访问。") }
    }
}
extension PeerSync: MCSessionDelegate {
    nonisolated func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        Task { @MainActor in
            guard self.sessions[peerID] === session else { return }
            switch state {
            case .connected: self.onStatus?("设备已连接，正在核验身份"); self.onConnected?(peerID)
            case .notConnected: self.sessions.removeValue(forKey: peerID); self.requested.remove(peerID); self.onDisconnected?(peerID); self.onStatus?("连接断开，未完成订单保留待同步")
            case .connecting: self.onStatus?("正在连接本店设备")
            @unknown default: break
            }
        }
    }
    nonisolated func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        Task { @MainActor in guard self.sessions[peerID] === session else { return }; self.onData?(data, peerID) }
    }
    nonisolated func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String, fromPeer peerID: MCPeerID) {}
    nonisolated func session(_ session: MCSession, didStartReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, with progress: Progress) {}
    nonisolated func session(_ session: MCSession, didFinishReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?) {}
}
