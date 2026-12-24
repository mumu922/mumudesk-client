import 'dart:convert';

/// Turns bridge/session failures into a useful message for the game panel.
/// The native bridge may surface a closed-session Option value as the generic
/// `Bad state`, which tells the user neither whether the session is reconnecting
/// nor whether retrying is safe.
String muMuGameErrorText(Object error) {
  final text = error.toString().trim();
  final stateMessage = text.startsWith('Bad state:')
      ? text.substring('Bad state:'.length).trim()
      : text;
  if ((text.contains('Bad state') &&
          (stateMessage.isEmpty ||
              stateMessage == 'No element' ||
              stateMessage == 'null' ||
              stateMessage == 'Bad state' ||
              text.contains('No element'))) ||
      text.contains('No session') ||
      text.contains('会话已关闭') ||
      text.contains('会话已断开') ||
      text.contains('正在重连')) {
    return '会话已关闭或正在重连，请确认连接状态后再刷新';
  }
  if (text.startsWith('Bad state:')) return stateMessage;
  return text.replaceFirst(RegExp(r'^(?:\w+Error|\w+Exception):\s*'), '');
}

/// A queued command, a confirmed change and a legacy send are separate states.
class MuMuGameFeedback {
  final String status;
  final String side;
  final String feature;
  final String code;
  final String? reason;
  final String fallback;
  final int? requestId;
  final int? profile;
  final int? fps;
  final bool? locked;
  final int? encoderTarget;
  final bool? background;
  final bool? canRestore;
  final int? grayscaleDisplay;
  final bool grayscaleEncoded;
  final bool hdrPreview;
  final Map<String, dynamic>? host444;
  final Map<String, dynamic>? viewer444;

  String? chromaRestriction(String? codec) {
    if (codec == null || codec.isEmpty || codec == '-') return '等待协商编码格式';
    if (codec == 'H265' || codec == 'H264') {
      return '被控端 $codec 硬编只提供 4:2:0，主控端不支持该格式的真彩解码';
    }
    if (codec != 'VP9' && codec != 'AV1') return '被控端 $codec 编码不提供 4:4:4';
    if (host444?[codec] == null) return '被控端未报告 $codec 真彩能力';
    if (host444?[codec] != true) return '被控端不支持 $codec 真彩编码';
    if (viewer444?[codec] != true) return '主控端未提供 $codec 真彩解码';
    return null;
  }
  final (int, int)? resolution;

  MuMuGameFeedback._(Map<String, dynamic> data)
      : status = data['status'] as String,
        side = data['side'] as String? ?? 'remote',
        feature = data['feature'] as String? ?? 'game_mode',
        code = data['code'] as String? ?? (data['status'] as String),
        reason = data['reason'] as String?,
        fallback = data['fallback'] as String? ?? '',
        requestId = data['id'] as int?,
        profile = data['profile'] as int?,
        fps = data['fps'] as int?,
        locked = data['locked'] as bool?,
        encoderTarget = data['target'] as int?,
        background = data['background'] as bool?,
        canRestore = data['canRestore'] as bool?,
        grayscaleDisplay = data['grayscale'] as int?,
        grayscaleEncoded = data['grayscaleEncoded'] == true,
        hdrPreview = data['hdrPreview'] == true,
        host444 = data['host444'] as Map<String, dynamic>?,
        viewer444 = data['viewer444'] as Map<String, dynamic>?,
        resolution = switch (data['resolution']) {
          [int width, int height] when width > 0 && height > 0 => (
              width,
              height
            ),
          _ => null,
        };

  factory MuMuGameFeedback.parse(String? raw) {
    if (raw == null || raw.isEmpty) {
      throw StateError('会话已断开或正在重连，请重新打开游戏模式');
    }
    final reply = MuMuGameFeedback._(jsonDecode(raw) as Map<String, dynamic>);
    if (reply.status == 'pending' && (reply.requestId ?? 0) <= 0) {
      throw const FormatException('缺少请求编号');
    }
    if (reply.hasSettings &&
        (!const {0, 1, 2, 3, 4, 60, 90, 120, 144}.contains(reply.profile) ||
            reply.fps == null ||
            reply.fps! < 5 ||
            reply.fps! > 144 ||
            reply.locked == null ||
            reply.canRestore == null ||
            (reply.status == 'fallback' && reply.resolution == null))) {
      throw const FormatException('游戏设置回执不完整，请刷新');
    }
    return reply;
  }

  bool get hasSettings => const {
        'applied',
        'fallback',
        'legacy',
        'save_failed',
        'legacy_save_failed',
      }.contains(status);

  String get description {
    final size = resolution;
    return switch (status) {
      'applied' when size != null => '远端已切换到 ${size.$1} × ${size.$2}',
      'applied' => '远端已确认设置',
      'fallback' when size != null => '远端不支持所选分辨率，实际使用 ${size.$1} × ${size.$2}',
      'legacy' => '旧版对端不提供回执，面板只显示本机请求值',
      'save_failed' => '远端已应用，本机偏好保存失败。重连后请重新设置',
      'legacy_save_failed' => '本机偏好保存失败，旧版对端无法确认',
      'denied' => '需要远端控制权限，请检查只看模式或授权状态',
      'invalid' => '参数无效或超出对端能力',
      'policy' => '本机策略或当前中转服务限制了画质与帧率设置',
      'changed' => '显示器已在其他地方更改，未覆盖该设置',
      'busy' => '其他会话仍在使用远端桌面，请稍后重试',
      'pending_other' => '上一条设置仍在等待回执，请稍后刷新',
      'timeout' => '未及时收到回执，远端状态未知，请刷新',
      'mismatch' => '远端返回值与请求不一致，请刷新',
      'unsupported' => '对端版本不支持此操作',
      'not_ready' =>
        reason?.isNotEmpty == true ? reason! : '远端能力尚未完成握手，请连接稳定后重试',
      'unavailable' => '远端无法应用此设置，请检查驱动、显示器或桌面状态',
      _ when reason?.isNotEmpty == true =>
        '$reason${fallback.isNotEmpty ? '（$fallback）' : ''}',
      _ => '无法确认对端状态，请刷新',
    };
  }
}
