import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart' show gFFI, showToast;
import 'package:flutter_hbb/common/formatter/id_formatter.dart';
import 'package:flutter_hbb/models/mumudesk_presence.dart';
import 'package:flutter_hbb/models/peer_model.dart';
import 'package:flutter_hbb/utils/mumudesk_credentials.dart';

import 'mumudesk_connect.dart';
import 'mumudesk_theme.dart';

Future<void> showMuMuDevicePanel(BuildContext context, Peer peer) async {
  final login = MuMuDeskCredential.currentLogin;
  final book = gFFI.abModel.peersModel;
  final selection = await showDialog<MuMuConnection>(
    context: context,
    builder: (dialog) => Dialog(
      backgroundColor: MuMuPalette.surface,
      insetPadding: const EdgeInsets.all(18),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 610),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: AnimatedBuilder(
              animation: book,
              builder: (_, __) {
                final current =
                    book.peers.where((p) => p.id == peer.id).firstOrNull;
                if (current == null ||
                    login != MuMuDeskCredential.currentLogin) {
                  return const Text('设备已移除或账号已切换，请关闭后重试。');
                }
                final presence = book.presence.status(current.id);
                final name = current.alias.isNotEmpty
                    ? current.alias
                    : current.hostname.isNotEmpty
                        ? current.hostname
                        : '地址簿设备';
                void open(MuMuConnection action) =>
                    Navigator.pop(dialog, action);
                final device = Container(
                  padding:
                      const EdgeInsets.symmetric(vertical: 22, horizontal: 12),
                  decoration: BoxDecoration(
                      color: const Color(0xffeef4f9),
                      borderRadius: BorderRadius.circular(14)),
                  child: Column(children: [
                    const Icon(Icons.desktop_windows_rounded,
                        size: 64, color: MuMuPalette.forest),
                    const SizedBox(height: 8),
                    Text(
                        current.platform.isEmpty
                            ? '系统信息暂不可用'
                            : current.platform,
                        style: muMuText(
                            fontSize: 12, color: MuMuPalette.inkMuted)),
                    const SizedBox(height: 6),
                    TextButton.icon(
                      onPressed: () async {
                        try {
                          await Clipboard.setData(
                              ClipboardData(text: current.id));
                          showToast('设备 ID 已复制');
                        } catch (_) {
                          showToast('复制失败，请检查剪贴板');
                        }
                      },
                      icon: const Icon(Icons.copy_rounded, size: 15),
                      label: Text(formatID(current.id),
                          style: muMuText(fontSize: 15, mono: true)),
                    ),
                  ]),
                );
                final actions = Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      FilledButton.icon(
                          icon: const Icon(Icons.desktop_windows_outlined,
                              size: 17),
                          label: const Text('进入桌面'),
                          onPressed: () => open(MuMuConnection.remote)),
                      for (final type in [
                        MuMuConnection.file,
                        MuMuConnection.terminal,
                        MuMuConnection.camera
                      ])
                        if (type.available(current))
                          ListTile(
                              contentPadding:
                                  const EdgeInsets.symmetric(horizontal: 8),
                              dense: true,
                              leading: Icon(type.icon, size: 19),
                              title: Text(type.label),
                              trailing: const Icon(Icons.chevron_right_rounded),
                              onTap: () => open(type)),
                    ]);
                return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        Expanded(
                            child: Text(name,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: muMuText(
                                    fontSize: 21,
                                    fontWeight: FontWeight.w800,
                                    color: MuMuPalette.ink))),
                        Icon(Icons.circle,
                            size: 8,
                            color: presence == MuMuPresence.online
                                ? MuMuPalette.online
                                : MuMuPalette.inkFaint),
                        const SizedBox(width: 6),
                        Text(presence.label),
                        IconButton(
                            tooltip: '关闭',
                            onPressed: () => Navigator.pop(dialog),
                            icon: const Icon(Icons.close_rounded, size: 18)),
                      ]),
                      const SizedBox(height: 12),
                      LayoutBuilder(
                          builder: (_, box) => box.maxWidth >= 456
                              ? Row(children: [
                                  Expanded(child: device),
                                  const SizedBox(width: 22),
                                  Expanded(child: actions)
                                ])
                              : Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                      device,
                                      const SizedBox(height: 12),
                                      actions
                                    ])),
                      const Divider(height: 28),
                      Text('更多工具',
                          style: muMuText(
                              fontSize: 13, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 6),
                      Wrap(spacing: 6, runSpacing: 4, children: [
                        for (final action in MuMuConnection.menu(current))
                          if (action != MuMuConnection.camera &&
                              action != MuMuConnection.terminal)
                            TextButton.icon(
                                icon: Icon(action.icon, size: 17),
                                onPressed: () => open(action),
                                label: Text(action.label)),
                      ])
                    ]);
              }),
        ),
      ),
    ),
  );
  if (selection == null ||
      !context.mounted ||
      login != MuMuDeskCredential.currentLogin) return;
  final current = book.peers.where((p) => p.id == peer.id).firstOrNull;
  if (current != null) await selection.open(context, current.id, peer: current);
}
