import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/widgets/peer_card.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/models/peer_model.dart';
import 'package:flutter_hbb/models/peer_tab_model.dart';

enum MuMuConnection {
  remote('远程控制', Icons.desktop_windows_rounded),
  file('传文件', Icons.folder_open_rounded),
  request('请求对方确认后连接', Icons.handshake_outlined),
  camera('远程摄像头', Icons.videocam_outlined),
  terminal('打开终端', Icons.terminal_rounded),
  cmd('Windows CMD', Icons.code_rounded),
  tcp('端口映射（TCP 隧道）', Icons.lan_outlined),
  rdp('远程桌面（RDP）', Icons.desktop_mac_outlined),
  ssh('SSH 终端', Icons.key_outlined),
  usbip('USB/IP 外设', Icons.usb_rounded);

  final String label;
  final IconData icon;
  const MuMuConnection(this.label, this.icon);

  bool get isTerminal => this == terminal || this == cmd;
  bool get isTunnel => this == tcp || this == ssh || this == usbip;

  bool available([Peer? peer]) {
    if (this == camera) return !isViewCameraMenuHidden();
    final platform = peer?.platform ?? '';
    final windowsPeer = platform.isEmpty || platform == kPeerPlatformWindows;
    if (isTerminal) {
      return platform != kPeerPlatformAndroid &&
          !isTerminalMenuHidden() &&
          (this != cmd || (isWindows && windowsPeer));
    }
    if (isTunnel || this == rdp) {
      return isDesktop &&
          platform != kPeerPlatformAndroid &&
          !isTcpTunnelingMenuHidden() &&
          (this == tcp || isWindows) &&
          (this != rdp || windowsPeer) &&
          (this != ssh || !isTerminalMenuHidden());
    }
    return true;
  }

  static Iterable<MuMuConnection> menu([Peer? peer]) =>
      values.where((m) => m != remote && m != file && m.available(peer));

  Future<void> open(BuildContext context, String id, {Peer? peer}) async {
    if (!available(peer)) return;
    final service = this == ssh || this == usbip || this == cmd ? name : null;
    final login = this == request ? 'request-approval' : '';
    if (peer != null) {
      connectInPeerTab(context, peer, PeerTabIndex.ab,
          isFileTransfer: this == file,
          isViewCamera: this == camera,
          isTerminal: isTerminal,
          isTcpTunneling: isTunnel,
          isRDP: this == rdp,
          desktopService: service,
          loginMethod: login);
      return;
    }
    await connect(context, id,
        isFileTransfer: this == file,
        isViewCamera: this == camera,
        isTerminal: isTerminal,
        isTcpTunneling: isTunnel,
        isRDP: this == rdp,
        desktopService: service,
        loginMethod: login);
  }
}
