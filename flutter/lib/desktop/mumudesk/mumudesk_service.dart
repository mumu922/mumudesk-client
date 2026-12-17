import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart' hide Dialog;
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/models/mumudesk_host.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/state_model.dart';

bool _changing = false;

bool serviceActionAllowed(MuMuHostStatus host, bool start) {
  if (bind.isDisableSettings() ||
      bind.isOutgoingOnly() ||
      isOptionFixed(kOptionStopService) ||
      bind.mainGetBuildinOption(key: kOptionHideGeneralSetting) == 'Y' ||
      (!start &&
          bind.mainGetBuildinOption(key: kOptionHideStopService) == 'Y')) {
    return false;
  }
  if (!isWindows) return true;
  if (!bind.mainIsInstalled()) return host.responding && host.stopped == start;
  return !host.changing &&
      host.service != 'unknown' &&
      host.needsStart == start;
}

Future<void> changeHostService(BuildContext context, bool start) async {
  if (!isWindows) {
    await start_service(start);
    return;
  }
  if (_changing) return;
  _changing = true;
  final model = gFFI.serverModel;
  try {
    final installed = bind.mainIsInstalled();
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(start ? '启动本机服务' : '停止本机服务'),
        content: Text(installed
            ? start
                ? '将请求管理员授权，注册并启动 Windows 服务，随系统启动。客户端可能重新打开。'
                : '将请求管理员授权，移除 Windows 服务并关闭开机自启。当前远控会话将断开，客户端可能重新打开。'
            : start
                ? '在当前程序运行期间接受连接。便携版不会注册开机自启服务。'
                : '停止接受远程连接，当前会话可能断开。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: Text(start ? '启动' : '停止')),
        ],
      ),
    );
    if (accepted != true || !context.mounted) return;
    final current = await model.readHostStatus();
    if (!context.mounted ||
        installed != bind.mainIsInstalled() ||
        !serviceActionAllowed(current, start) ||
        (stateGlobal.videoConnCount.value > 0 && await canBeBlocked())) {
      showToast('服务状态或权限已变化，未执行操作。');
      return;
    }
    // Installed clients can restart during this call. Boot-time state is
    // always read from SCM again by the new process.
    await mainSetBoolOption(kOptionStopService, !start);
    for (var attempt = 0; attempt < 5; attempt++) {
      final host = await model.readHostStatus();
      if (installed && !start && host.service == 'missing') {
        showToast('已移除 Windows 服务和开机自启。');
        return;
      }
      if ((!installed || (start && host.service == 'running')) &&
          host.responding &&
          host.stopped != start) {
        showToast(start ? '被控进程已响应，联网状态请查看本机服务。' : '已停止接受远程连接。');
        return;
      }
      if (attempt != 4) {
        await Future<void>.delayed(const Duration(milliseconds: 450));
      }
    }
    showToast('未确认服务变更，请检查管理员授权及系统服务状态。');
  } catch (_) {
    showToast('服务操作未确认，请在通用设置中重新读取。');
    await model.readHostStatus();
  } finally {
    _changing = false;
  }
}
