// Only local descriptions go into the copyable status panel. The original
// error may contain a peer-provided message or a network endpoint.
String muMuConnectionIssue(String message) {
  final reason = message.trim().toLowerCase();
  if (reason.contains('remote desktop is offline') || reason == 'offline') {
    return '对方设备离线。请确认被控端显示在线后重试。';
  }
  if (reason.contains('id does not exist') || reason.endsWith('invalid id')) {
    return '设备 ID 无效或不存在。请核对被控端当前的 ID。';
  }
  if (reason.contains('key mismatch') || reason.contains('handshake failed')) {
    return '身份校验失败。请确认双方使用最新官方客户端。';
  }
  if (reason.contains('reset by the peer') || reason.contains('10054')) {
    return '连接被重置。请确认对方服务仍在运行，再尝试重新连接。';
  }
  if (reason.contains('relay server')) {
    return '中转连接失败。请在网络设置中刷新中转目录并检查节点延迟。';
  }
  if (reason.contains('rendezvous server')) {
    return '无法联系 ID 服务器。请检查本机网络和代理设置。';
  }
  if (reason.contains('timeout') || reason.contains('deadline')) {
    return '连接超时。请确认双方网络可用，再尝试强制中转。';
  }
  if (reason.startsWith('failed to add session')) {
    return '无法创建本地会话。请关闭此设备的旧窗口后重试。';
  }
  return '未能继续连接。请查看错误提示，核对设备状态后重试。';
}
