import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart' show showToast;
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/utils/http_service.dart' as http;
import 'package:flutter_hbb/utils/mumudesk_credentials.dart';

import 'mumudesk_theme.dart';

class MuMuPointsCard extends StatefulWidget {
  const MuMuPointsCard({super.key});

  @override
  State<MuMuPointsCard> createState() => _MuMuPointsCardState();
}

class _MuMuPointsCardState extends State<MuMuPointsCard> {
  bool _loading = false;
  bool _redeeming = false;
  bool _isolated = false;
  String? _error;
  double? _balance;
  double? _reserved;
  List<Map<String, dynamic>> _ledger = const [];
  List<Map<String, dynamic>> _products = const [];

  String _pointsText(Object? value) {
    final number = value is num ? value.toDouble() : double.tryParse('$value');
    if (number == null || !number.isFinite) return '未知';
    final normalized = number.abs() < 0.005 ? 0.0 : number;
    return '${normalized.toStringAsFixed(2)} 分';
  }

  String _ledgerLabel(Object? value) {
    switch ('$value'.trim().toLowerCase()) {
      case 'initial-grant':
      case 'welcome':
        return '初始赠送';
      case 'redeem':
        return '积分兑换';
      case 'admin':
        return '管理员调整';
      case 'credit':
        return '入账';
      case 'debit':
        return '扣除';
      case 'refund':
        return '退回';
      case 'pool':
      case 'public_pool':
        return '公共池';
      case 'official':
      case 'official_relay':
        return '官方中转';
      case 'contributor':
      case 'contribution':
      case 'contribution_relay':
        return '贡献节点';
      case 'direct':
      case 'p2p':
      case 'webrtc':
        return '打洞直连';
      case 'settled':
        return '已结算';
      case 'pending':
        return '待结算';
      case 'anomaly':
        return '异常';
      case 'unknown':
        return '未知';
      default:
        return value == null || '$value' == '—' || '$value'.isEmpty
            ? '未提供'
            : '$value';
    }
  }

  Map<String, String> get _headers => {
        'Accept': 'application/json',
        'Content-Type': 'application/json',
        'Authorization':
            'Bearer ${bind.mainGetLocalOption(key: 'access_token')}',
      };

  Future<Uri> _server() async {
    final uri = Uri.parse(await bind.mainGetApiServer());
    if (uri.scheme != 'https' &&
        !(uri.scheme == 'http' && uri.host == '127.0.0.1')) {
      throw const FormatException('积分接口需要 HTTPS 连接');
    }
    return uri;
  }

  Map<String, dynamic>? _body(http.Response response) {
    try {
      final value = jsonDecode(utf8.decode(response.bodyBytes));
      return value is Map ? Map<String, dynamic>.from(value) : null;
    } catch (_) {
      return null;
    }
  }

  dynamic _first(Map<String, dynamic> body, List<String> keys) {
    for (final key in keys) {
      if (body.containsKey(key) && body[key] != null) return body[key];
    }
    return null;
  }

  Future<void> _refresh() async {
    if (MuMuDeskCredential.currentLogin == null) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final server = await _server();
      final balanceResponse = await http
          .get(server.resolve('/api/points/balance'), headers: _headers);
      final balance = _body(balanceResponse);
      if (balanceResponse.statusCode != 200 || balance == null) {
        throw FormatException(balance?['error']?.toString() ?? '余额读取失败');
      }
      final ledgerResponse = await http
          .get(server.resolve('/api/points/ledger'), headers: _headers);
      final ledger = _body(ledgerResponse);
      if (ledgerResponse.statusCode != 200 || ledger == null) {
        throw FormatException(ledger?['error']?.toString() ?? '积分流水读取失败');
      }
      final productsResponse = await http
          .get(server.resolve('/api/points/products'), headers: _headers);
      final products = _body(productsResponse);
      // Products are optional for accounts with no redeemable offers. A
      // missing products endpoint must not hide a valid balance and ledger.
      final productsError = productsResponse.statusCode != 200 || products == null;
      if (!mounted) return;
      setState(() {
        _isolated = server.host == '127.0.0.1' ||
            balance['source'] == 'local-isolated' ||
            ledger['source'] == 'local-isolated' ||
            products?['source'] == 'local-isolated';
        final balanceValue = _first(balance,
            const ['balance_points', 'balance', 'points', 'available_points']);
        final reservedValue =
            _first(balance, const ['reserved_points', 'reserved']);
        final ledgerValue =
            _first(ledger, const ['items', 'entries', 'ledger']);
        final productsValue = productsError
            ? const <dynamic>[]
            : _first(products!, const ['items', 'products', 'data']);
        _balance = balanceValue is num ? balanceValue.toDouble() : null;
        _reserved = reservedValue is num ? reservedValue.toDouble() : null;
        _ledger = (ledgerValue is List)
            ? ledgerValue
                .whereType<Map>()
                .map((e) => Map<String, dynamic>.from(e))
                .toList()
            : const [];
        _products = (productsValue is List)
            ? productsValue
                .whereType<Map>()
                .map((e) => Map<String, dynamic>.from(e))
                .toList()
            : const [];
      });
    } catch (e) {
      if (mounted) {
        setState(
            () => _error = e.toString().replaceFirst('FormatException: ', ''));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _redeem(Object id, double points) async {
    if (!mounted || _redeeming || _loading) return;
    setState(() => _redeeming = true);
    try {
      final requestId = 'desktop-${DateTime.now().microsecondsSinceEpoch}';
      final response = await http.post(
        (await _server()).resolve('/api/points/redeem'),
        headers: _headers,
        body: jsonEncode({'product_id': id, 'request_id': requestId}),
      );
      if (!mounted) return;
      final body = _body(response);
      if ((response.statusCode != 200 && response.statusCode != 201) ||
          body?['error'] != null) {
        throw FormatException(body?['error']?.toString() ?? '兑换未确认');
      }
      final receipt = body?['receipt'];
      if (body == null ||
          body['ok'] != true ||
          body['status'] != 'settled' ||
          receipt is! Map ||
          receipt['request_id'] != requestId ||
          receipt['product_id']?.toString() != id.toString() ||
          double.tryParse('${receipt['points']}') != points) {
        throw const FormatException('兑换未确认，请刷新流水后核对');
      }
      showToast(_isolated || body['source'] == 'local-isolated'
          ? '本地隔离测试已结算，不计入正式积分'
          : '兑换已结算，扣除${_pointsText(points)}');
      await _refresh();
    } catch (e) {
      showToast(e.toString().replaceFirst('FormatException: ', ''));
    } finally {
      if (mounted) setState(() => _redeeming = false);
    }
  }

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final loggedIn = MuMuDeskCredential.currentLogin != null;
    return MuMuSettingsCard(
      icon: Icons.stars_rounded,
      title: '贡献与积分',
      subtitle: !loggedIn
          ? '登录后查看积分状态。'
          : _isolated
              ? '本地隔离测试（local-isolated），不计入正式积分。'
              : '余额、流水和兑换均以服务端回执为准。',
      trailing: IconButton(
          onPressed: _loading || _redeeming || !loggedIn ? null : _refresh,
          icon: const Icon(Icons.refresh_rounded, size: 18)),
      children: [
        if (!loggedIn)
          Text('请先登录账号，客户端不会显示本地伪造余额。',
              style: muMuText(fontSize: 12, color: MuMuPalette.inkMuted))
        else ...[
          Row(children: [
            _metric('可用余额', _pointsText(_balance)),
            const SizedBox(width: 10),
            _metric('已预留', _pointsText(_reserved)),
          ]),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(_error!,
                style: muMuText(fontSize: 11.5, color: MuMuPalette.coral)),
          ],
          const SizedBox(height: 12),
          Text('最近流水',
              style: muMuText(fontSize: 13, fontWeight: FontWeight.w700)),
          const SizedBox(height: 5),
          if (_ledger.isEmpty)
            Text('暂无服务端流水',
                style: muMuText(fontSize: 11.5, color: MuMuPalette.inkMuted))
          else
            ..._ledger.take(5).map((entry) => _ledgerRow(entry)),
          if (_products.isNotEmpty) ...[
            const Divider(height: 22, color: MuMuPalette.border),
            Text('可兑换项目',
                style: muMuText(fontSize: 13, fontWeight: FontWeight.w700)),
            const SizedBox(height: 5),
            ..._products.take(4).map((product) => _productRow(product)),
          ],
        ],
      ],
    );
  }

  Widget _metric(String label, String value) => Expanded(
        child: Container(
          padding: const EdgeInsets.all(11),
          decoration: BoxDecoration(
              color: MuMuPalette.cream,
              borderRadius: BorderRadius.circular(12)),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label,
                style: muMuText(fontSize: 11, color: MuMuPalette.inkMuted)),
            const SizedBox(height: 4),
            Text(value,
                style: muMuText(fontSize: 16, fontWeight: FontWeight.w800)),
          ]),
        ),
      );

  Widget _ledgerRow(Map<String, dynamic> entry) {
    final points = entry['points'] ?? entry['delta'];
    final reason = entry['reason']?.toString().trim() ?? '';
    final kind = _ledgerLabel(
        reason.isNotEmpty ? reason : entry['kind'] ?? entry['status']);
    final route = _ledgerLabel(entry['route']);
    final session = entry['session_id']?.toString() ?? '';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(children: [
        Expanded(
            child: Text('$kind · $route${session.isEmpty ? '' : ' · $session'}',
                style: muMuText(fontSize: 11.5))),
        Text(_pointsText(points),
            style: muMuText(fontSize: 11.5, fontWeight: FontWeight.w700)),
      ]),
    );
  }

  Widget _productRow(Map<String, dynamic> product) {
    final title =
        product['name']?.toString() ?? product['title']?.toString() ?? '服务端商品';
    final id = product['product_id'] ?? product['id'];
    final price =
        product['points_cost'] ?? product['points'] ?? product['price_points'];
    final cost = double.tryParse('$price');
    final points = cost != null && cost.isFinite && cost >= 0 ? cost : null;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(children: [
        Expanded(child: Text(title, style: muMuText(fontSize: 11.5))),
        Text(points == null ? '服务端未定价' : _pointsText(points),
            style: muMuText(fontSize: 11.5, color: MuMuPalette.inkMuted)),
        const SizedBox(width: 7),
        TextButton(
            onPressed: _loading ||
                    _redeeming ||
                    points == null ||
                    id == null ||
                    '$id'.trim().isEmpty
                ? null
                : () => _redeem(id, points),
            child: const Text('兑换')),
      ]),
    );
  }
}
