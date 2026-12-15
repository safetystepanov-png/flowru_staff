import 'staff_preparation_dialog.dart';
import '../../../push/data/staff_cancellation_alerts.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'staff_ticket_logic.dart';
import 'staff_queue_ui.dart';
import 'staff_order_payment_display.dart';
import '../../../../flowru_future_ui.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:ui';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../../../auth/data/auth_storage.dart';
import '../../../auth/data/user_api.dart';
import '../../../../core/config/app_config.dart';
import 'staff_client_spend_screen.dart';

const Color _mint = Color(0xFF0BAEBB);
const Color _mintLight = Color(0xFF42E8DF);
const Color _deep = Color(0xFF064B64);
const Color _ink = futureInk;
const Color _soft = futureSoft;
const Color _bg = Color(0xFFEFF8F9);
const Color _stroke = Color(0xFFD8E9EE);
const Color _orange = Color(0xFFFFA51E);
const Color _blue = Color(0xFF246BFF);
const Color _green = Color(0xFF22C55E);
const Color _red = Color(0xFFFF6A5E);

class StaffPreordersScreen extends StatefulWidget {
  final int establishmentId;
  final String establishmentName;

  const StaffPreordersScreen({
    super.key,
    required this.establishmentId,
    required this.establishmentName,
  });

  @override
  State<StaffPreordersScreen> createState() => _StaffPreordersScreenState();
}

class _StaffPreordersScreenState extends State<StaffPreordersScreen> {
  // FLOWRU_PREORDERS_CYRILLIC_FIX_V1_20260914
  // FLOWRU_PREORDERS_FLAT_V2_20260914
  // FLOWRU_STAFF_PREORDERS_V2_20260818
  bool _loading = true;
  bool _fetching = false;
  bool _updating = false;
  bool _choosingPrepareTime = false;
  String? _error;
  List<_PreorderItem> _items = [];

  // FLOWRU_STAFF_PREORDER_AVAILABILITY_UI_V1_20260908
  QueueStage? _filter;
  int _preorderSection = 0;
  bool _catalogLoading = false;
  bool _catalogLoaded = false;
  String? _catalogError;
  List<_StaffCatalogItem> _catalogItems = [];
  final Set<int> _catalogUpdatingIds = <int>{};

  // FLOWRU_PREORDERS_PREMIUM_V4_20260909
  String _catalogCategory = '__all__';
  bool _catalogStopOnly = false;
  String _catalogQuery = '';
  final _catalogSearchController = TextEditingController();

  // FLOWRU_AVAILABILITY_PREMIUM_V2_20260909

  Timer? _clockTicker;
  bool _pollFailed = false;
  Timer? _urgencyTicker;
  StreamSubscription<RemoteMessage>? _cancelSubscription;
  Set<String> _rememberedActive = {};
  final _cancelledByThisScreen = <String>{};

  @override
  void initState() {
    super.initState();
    _clockTicker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted &&
          _preorderSection == 0 &&
          _filter != QueueStage.issued &&
          _items.any(
            (order) =>
                order.status == 'in_work' ||
                order.status == 'new' ||
                order.status == 'ready',
          )) {
        setState(() {});
      }
    });
    _urgencyTicker = Timer.periodic(const Duration(seconds: 20), (_) {
      if (mounted && !_updating) _load(silent: true);
    });

    if (Firebase.apps.isNotEmpty) {
      _cancelSubscription = FirebaseMessaging.onMessage.listen((message) {
        if (message.data['type'] == 'preorder_cancelled' &&
            '${message.data['establishment_id']}' ==
                '${widget.establishmentId}') {
          _load(silent: true);
        }
      });
    }
    _load();
  }

  @override
  void dispose() {
    _cancelSubscription?.cancel();
    _catalogSearchController.dispose();
    _clockTicker?.cancel();
    _urgencyTicker?.cancel();

    super.dispose();
  }

  Future<String> _token() async {
    final token = await AuthStorage.getAccessToken();
    if (token == null || token.trim().isEmpty) {
      throw Exception('Сессия истекла. Войдите заново.');
    }
    return token.trim();
  }

  // FLOWRU_PREORDER_STAFF_SPEND_V2
  Future<void> _openClientSpend(_PreorderItem item) async {
    final clientId = item.clientId;

    if (clientId == null || clientId <= 0) {
      return;
    }

    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => StaffClientSpendScreen(
          establishmentId: widget.establishmentId,
          establishmentName: widget.establishmentName,
          clientId: clientId.toString(),
          clientName: item.clientName.trim().isEmpty
              ? '\u041a\u043b\u0438\u0435\u043d\u0442'
              : item.clientName.trim(),
        ),
      ),
    );

    if (mounted) {
      await _load();
    }
  }

  Future<String> _refreshAccessToken() async {
    final refreshToken = await AuthStorage.getRefreshToken();
    if (refreshToken == null || refreshToken.trim().isEmpty) {
      throw Exception('Сессия истекла. Войдите заново.');
    }

    final result = await UserApi().refresh(
      refreshToken: refreshToken.trim(),
      deviceId: kIsWeb ? 'staff-web' : 'staff-mobile',
      platform: kIsWeb ? 'web' : 'mobile',
    );

    if (!result.ok || result.accessToken.trim().isEmpty) {
      throw Exception('Сессия истекла. Войдите заново.');
    }

    await AuthStorage.saveAccessToken(result.accessToken.trim());

    if (result.refreshToken.trim().isNotEmpty) {
      await AuthStorage.saveRefreshToken(result.refreshToken.trim());
    }

    return result.accessToken.trim();
  }

  Future<Map<String, String>> _headers({
    bool json = false,
    bool forceRefresh = false,
  }) async {
    final token = forceRefresh ? await _refreshAccessToken() : await _token();

    return {
      'Authorization': 'Bearer $token',
      'Accept': 'application/json',
      if (json) 'Content-Type': 'application/json',
    };
  }

  Future<void> _selectPreorderSection(int index) async {
    if (_preorderSection == index) return;

    setState(() {
      _preorderSection = index;
    });

    if (index == 1 && !_catalogLoaded && !_catalogLoading) {
      await _loadCatalog();
    }
  }

  Future<void> _loadCatalog() async {
    if (_catalogLoading) return;

    setState(() {
      _catalogLoading = true;
      _catalogError = null;
    });

    try {
      final uri = Uri.parse(
        '${AppConfig.baseUrl}/api/v1/staff/preorders/catalog'
        '?establishment_id=${widget.establishmentId}',
      );

      var response = await http.get(uri, headers: await _headers());

      if (response.statusCode == 401 || response.statusCode == 403) {
        response = await http.get(
          uri,
          headers: await _headers(forceRefresh: true),
        );
      }

      if (response.statusCode != 200) {
        throw Exception(
          _catalogStatusErrorMessage(response.statusCode, response.body),
        );
      }

      final decoded = jsonDecode(response.body) as Map<String, dynamic>;
      final rawItems = (decoded['items'] as List?) ?? const [];
      final parsed = rawItems
          .whereType<Map>()
          .map((raw) => _StaffCatalogItem.fromJson(raw.cast<String, dynamic>()))
          .where((item) => item.id > 0 && item.name.trim().isNotEmpty)
          .toList();

      if (!mounted) return;

      setState(() {
        _catalogItems = parsed;
        _catalogLoaded = true;
        _catalogLoading = false;
        _catalogError = null;
      });
    } catch (e) {
      if (!mounted) return;

      final message = e.toString().replaceFirst('Exception: ', '').trim();

      setState(() {
        _catalogLoading = false;
        _catalogError = message.isEmpty
            ? '\u041d\u0435 \u0443\u0434\u0430\u043b\u043e\u0441\u044c \u0437\u0430\u0433\u0440\u0443\u0437\u0438\u0442\u044c \u043d\u0430\u043b\u0438\u0447\u0438\u0435'
            : message;
      });
    }
  }

  String _catalogStatusErrorMessage(int statusCode, String body) {
    if (statusCode == 401 || statusCode == 403) {
      return '\u0421\u0435\u0441\u0441\u0438\u044f \u0438\u0441\u0442\u0435\u043a\u043b\u0430. \u0412\u043e\u0439\u0434\u0438\u0442\u0435 \u0437\u0430\u043d\u043e\u0432\u043e.';
    }

    try {
      final decoded = jsonDecode(body);

      if (decoded is Map && decoded['detail'] != null) {
        final detail = decoded['detail'].toString().trim();
        if (detail.isNotEmpty) return detail;
      }
    } catch (_) {}

    return '\u041d\u0435 \u0443\u0434\u0430\u043b\u043e\u0441\u044c \u043e\u0431\u043d\u043e\u0432\u0438\u0442\u044c \u043d\u0430\u043b\u0438\u0447\u0438\u0435';
  }

  Future<void> _setCatalogAvailability(
    _StaffCatalogItem item,
    bool value,
  ) async {
    if (_catalogUpdatingIds.contains(item.id)) return;

    final oldValue = item.isAvailable;

    setState(() {
      _catalogUpdatingIds.add(item.id);
      item.isAvailable = value;
    });

    try {
      final uri = Uri.parse(
        '${AppConfig.baseUrl}/api/v1/staff/preorders/catalog/'
        '${item.id}/availability',
      );

      final payload = <String, dynamic>{
        'establishment_id': widget.establishmentId,
        'is_available': value,
      };

      var response = await http.post(
        uri,
        headers: await _headers(json: true),
        body: jsonEncode(payload),
      );

      if (response.statusCode == 401 || response.statusCode == 403) {
        response = await http.post(
          uri,
          headers: await _headers(json: true, forceRefresh: true),
          body: jsonEncode(payload),
        );
      }

      if (response.statusCode != 200) {
        throw Exception(
          _catalogStatusErrorMessage(response.statusCode, response.body),
        );
      }

      if (!mounted) return;

      setState(() {
        _catalogUpdatingIds.remove(item.id);
        _catalogError = null;
      });
    } catch (e) {
      if (!mounted) return;

      final message = e.toString().replaceFirst('Exception: ', '').trim();

      setState(() {
        item.isAvailable = oldValue;
        _catalogUpdatingIds.remove(item.id);
        _catalogError = message.isEmpty
            ? '\u041d\u0435 \u0443\u0434\u0430\u043b\u043e\u0441\u044c \u0438\u0437\u043c\u0435\u043d\u0438\u0442\u044c \u043d\u0430\u043b\u0438\u0447\u0438\u0435'
            : message;
      });
    }
  }

  Future<void> _load({bool silent = false}) async {
    if (_fetching || !mounted) return;
    _fetching = true;
    setState(() {
      if (!silent) _loading = true;
      _error = null;
    });

    try {
      final uri = Uri.parse(
        '${AppConfig.baseUrl}/api/v1/staff/preorders?establishment_id=${widget.establishmentId}&limit=100',
      );

      var response = await http
          .get(uri, headers: await _headers())
          .timeout(const Duration(seconds: 15));

      if (response.statusCode == 401 || response.statusCode == 403) {
        response = await http
            .get(uri, headers: await _headers(forceRefresh: true))
            .timeout(const Duration(seconds: 15));
      }

      if (response.statusCode != 200) {
        throw Exception(
          _statusErrorMessage(response.statusCode, response.body),
        );
      }

      final decoded = jsonDecode(response.body) as Map<String, dynamic>;
      final rawItems = List<dynamic>.from(
        (decoded['items'] as List?) ?? const [],
      );
      // Load cancellation history through the existing filtered route. Keep the
      // working unfiltered server query and all of its active orders unchanged.
      final cancelledUri = Uri.parse(
        '${AppConfig.baseUrl}/api/v1/staff/preorders?establishment_id=${widget.establishmentId}&status=cancelled&limit=50',
      );
      try {
        var cancelledResponse = await http
            .get(cancelledUri, headers: await _headers())
            .timeout(const Duration(seconds: 5));
        if (cancelledResponse.statusCode == 401 ||
            cancelledResponse.statusCode == 403) {
          cancelledResponse = await http
              .get(cancelledUri, headers: await _headers(forceRefresh: true))
              .timeout(const Duration(seconds: 5));
        }
        if (cancelledResponse.statusCode == 200) {
          final cancelledBody =
              jsonDecode(cancelledResponse.body) as Map<String, dynamic>;
          final known = rawItems
              .whereType<Map>()
              .map((row) => row['id'].toString())
              .toSet();
          for (final row
              in (cancelledBody['items'] as List? ?? const [])
                  .whereType<Map>()) {
            if (row['status'] == 'cancelled' &&
                known.add(row['id'].toString())) {
              rawItems.add(row);
            }
          }
        } else {
          debugPrint(
            'Cancellation history HTTP ${cancelledResponse.statusCode}',
          );
        }
      } catch (_) {
        // History failure must never discard a successfully loaded main list.
        debugPrint(
          'Cancellation history unavailable; main order list retained',
        );
      }

      final preferences = await SharedPreferences.getInstance();
      _rememberedActive.addAll(
        preferences.getStringList(
              'flowru_active_preorders_v1:${widget.establishmentId}',
            ) ??
            [],
      );
      final previouslyActive = {
        ..._rememberedActive,
        ..._items
            .where((e) => ['new', 'in_work', 'ready'].contains(e.status))
            .map((e) => e.id.toString()),
      };
      final canceledNow = rawItems
          .whereType<Map>()
          .where(
            (e) =>
                e['status'] == 'cancelled' &&
                previouslyActive.contains(e['id'].toString()) &&
                !_cancelledByThisScreen.contains(e['id'].toString()),
          )
          .toList();
      for (final row in canceledNow) {
        unawaited(
          StaffCancellationAlerts.receive({
            'type': 'preorder_cancelled',
            'establishment_id': widget.establishmentId,
            'preorder_id': row['id'],
          }),
        );
      }
      _rememberedActive = rawItems
          .whereType<Map>()
          .where((row) => ['new', 'in_work', 'ready'].contains(row['status']))
          .map((row) => row['id'].toString())
          .toSet();
      await preferences.setStringList(
        'flowru_active_preorders_v1:${widget.establishmentId}',
        _rememberedActive.toList(),
      );

      if (!mounted) return;
      setState(() {
        _pollFailed = false;
        _items = rawItems
            .map(
              (e) => _PreorderItem.fromJson((e as Map).cast<String, dynamic>()),
            )
            .toList();
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _pollFailed = true;
        final message = e.toString().replaceFirst('Exception: ', '').trim();
        _loading = false;
        if (!silent)
          _error = message.isEmpty
              ? 'Не удалось загрузить предзаказы'
              : message;
      });
    } finally {
      _fetching = false;
    }
  }

  String _statusErrorMessage(int statusCode, String body) {
    if (statusCode == 401 || statusCode == 403) {
      return 'Сессия истекла. Войдите заново.';
    }

    try {
      final decoded = jsonDecode(body);
      if (decoded is Map && decoded['detail'] != null) {
        final detail = decoded['detail'].toString().trim();

        if (detail.toLowerCase().contains('invalid token')) {
          return 'Сессия истекла. Войдите заново.';
        }

        if (detail.isNotEmpty) return detail;
      }
    } catch (_) {}

    if (statusCode == 400) {
      return 'Проверьте сумму чека и настройки начисления';
    }

    return 'Не удалось обновить статус';
  }

  double? _parseAmount(String raw) {
    final normalized = raw
        .trim()
        .replaceAll(' ', '')
        .replaceAll('₽', '')
        .replaceAll(',', '.');

    if (normalized.isEmpty) return null;

    final value = double.tryParse(normalized);
    if (value == null || value <= 0) return null;

    return value;
  }

  String _formatMoney(double value) {
    if (value == value.roundToDouble()) return value.round().toString();
    return value.toStringAsFixed(2).replaceAll(RegExp(r'\.?0+$'), '');
  }

  Future<double?> _askCompletedAmount(_PreorderItem item) async {
    final controller = TextEditingController(
      text: item.amountTotal != null && item.amountTotal! > 0
          ? _formatMoney(item.amountTotal!)
          : '',
    );

    String? localError;

    final result = await showDialog<double>(
      context: context,
      barrierDismissible: !_updating,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              backgroundColor: Colors.white,
              surfaceTintColor: Colors.transparent,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(28),
              ),
              titlePadding: const EdgeInsets.fromLTRB(22, 22, 22, 0),
              contentPadding: const EdgeInsets.fromLTRB(22, 14, 22, 0),
              actionsPadding: const EdgeInsets.fromLTRB(18, 4, 18, 18),
              title: Row(
                children: [
                  Container(
                    width: 46,
                    height: 46,
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [
                          Color(0xFF1ECAD3),
                          Color(0xFF118EAF),
                          Color(0xFF0B4E73),
                        ],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: const Icon(
                      Icons.payments_rounded,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Text(
                      'Сумма чека',
                      style: TextStyle(
                        color: _ink,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                ],
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Введите сумму, которую клиент оплатил за заказ. После выдачи Flowru автоматически начислит бонусы.',
                    style: TextStyle(
                      color: _soft,
                      fontSize: 13.5,
                      height: 1.35,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: controller,
                    autofocus: true,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    textInputAction: TextInputAction.done,
                    decoration: InputDecoration(
                      labelText: 'Сумма чека, ₽',
                      hintText: 'Например, 350',
                      errorText: localError,
                      filled: true,
                      fillColor: _bg,
                      prefixIcon: const Icon(Icons.payments_rounded),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(20),
                        borderSide: const BorderSide(color: _stroke),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(20),
                        borderSide: const BorderSide(color: _stroke),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(20),
                        borderSide: const BorderSide(color: _mint, width: 1.7),
                      ),
                    ),
                    onSubmitted: (_) {
                      final amount = _parseAmount(controller.text);
                      if (amount == null) {
                        setDialogState(() {
                          localError = 'Введите сумму больше 0';
                        });
                        return;
                      }
                      Navigator.of(dialogContext).pop(amount);
                    },
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: const Text(
                    'Назад',
                    style: TextStyle(color: _soft, fontWeight: FontWeight.w900),
                  ),
                ),
                ElevatedButton(
                  onPressed: () {
                    final amount = _parseAmount(controller.text);
                    if (amount == null) {
                      setDialogState(() {
                        localError = 'Введите сумму больше 0';
                      });
                      return;
                    }
                    Navigator.of(dialogContext).pop(amount);
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _deep,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 13,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(18),
                    ),
                  ),
                  child: const Text(
                    'Выдать',
                    style: TextStyle(fontWeight: FontWeight.w900),
                  ),
                ),
              ],
            );
          },
        );
      },
    );

    controller.dispose();
    return result;
  }

  Future<void> _completePreorder(_PreorderItem item) async {
    if (_updating) return;

    if (item.details['payment_id'] != null) {
      final result = await Navigator.of(context).push<Map<String, dynamic>>(
        MaterialPageRoute(
          builder: (_) => _FutureHandoffScreen(
            item: item,
            request: (body) async {
              final uri = Uri.parse(
                '${AppConfig.baseUrl}/api/v1/staff/preorders/${item.id}/handoff-preview',
              );
              var response = await http.post(
                uri,
                headers: await _headers(json: true),
                body: jsonEncode(body),
              );
              if (response.statusCode == 401 || response.statusCode == 403)
                response = await http.post(
                  uri,
                  headers: await _headers(json: true, forceRefresh: true),
                  body: jsonEncode(body),
                );
              if (response.statusCode != 200)
                throw Exception(
                  _statusErrorMessage(response.statusCode, response.body),
                );
              return Map<String, dynamic>.from(
                jsonDecode(response.body) as Map,
              );
            },
          ),
        ),
      );
      if (result != null && mounted)
        await _setStatus(
          item,
          'completed',
          amountTotal: item.amountTotal ?? 0,
          handoff: result,
        );
      return;
    }

    final amount = await _askCompletedAmount(item);
    if (amount == null) return;

    await _setStatus(item, 'completed', amountTotal: amount);
  }

  DateTime? _requestedTimeOf(_PreorderItem item) {
    if (item.pickupType == 'at_time') {
      return DateTime.tryParse(
        item.details['pickup_at']?.toString() ?? '',
      )?.toLocal();
    }
    if (item.pickupType == 'in_minutes' && (item.pickupMinutes ?? 0) > 0) {
      return DateTime.tryParse(
        item.createdAt,
      )?.toLocal().add(Duration(minutes: item.pickupMinutes!));
    }
    return null;
  }

  Future<void> _acceptWithPrepareTime(
    _PreorderItem item, {
    bool resend = false,
  }) async {
    if (_updating || _choosingPrepareTime) return;
    _choosingPrepareTime = true;
    StaffPreparationChoice? chosen;
    int? courier;
    try {
      final uri = Uri.parse(
        '${AppConfig.baseUrl}/api/v1/staff/preorders/prepare-settings?establishment_id=${widget.establishmentId}',
      );
      var response = await http.get(uri, headers: await _headers());
      if (response.statusCode == 401 || response.statusCode == 403) {
        response = await http.get(
          uri,
          headers: await _headers(forceRefresh: true),
        );
      }
      if (response.statusCode != 200)
        throw Exception(
          _statusErrorMessage(response.statusCode, response.body),
        );
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final minimum = int.tryParse('${data['minimum_minutes']}');
      if (minimum == null || minimum < 1 || minimum > 180)
        throw Exception('Не удалось получить время приготовления');
      if (!mounted) return;
      if (item.isDelivery) {
        courier = await _chooseCourier(item);
        if (courier == null || !mounted) return;
      }
      chosen = await showDialog<StaffPreparationChoice>(
        context: context,
        builder: (context) => StaffPreparationDialog(
          minimum: minimum,
          requested: _requestedTimeOf(item),
          respectRequestedFloor: item.pickupType == 'at_time',
        ),
      );
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))),
        );
    } finally {
      _choosingPrepareTime = false;
    }
    if (chosen != null && mounted)
      await _setStatus(
        item,
        'in_work',
        prepareMinutes: chosen.minutes,
        acceptClientTime: chosen.acceptClientTime,
        courierId: courier,
        resendTimeOffer: resend,
      );
  }

  Future<bool> _v4ConfirmPickupTerminal(_PreorderItem item) async {
    final s = item.details['offline_settlement'];
    if (item.establishmentId != 2 ||
        item.isDelivery ||
        s is! Map ||
        s['method'] != 'terminal')
      return true;
    if (s['collected'] == true) return true;
    final amount = s['amount_kopeks'];
    if (item.status != 'ready' || amount is! int || amount <= 0) {
      throw Exception('Некорректная сумма или статус заказа');
    }
    String reference = '';
    final receipt = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Подтверждение оплаты терминалом'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Получено: ${(amount / 100).toStringAsFixed(2)} ₽. Подтверждайте только после успешной оплаты.',
            ),
            TextField(
              maxLength: 200,
              decoration: const InputDecoration(labelText: 'Номер чека'),
              onChanged: (v) => reference = v.trim(),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Отмена'),
          ),
          TextButton(
            onPressed: () {
              if (reference.isNotEmpty) Navigator.pop(ctx, reference);
            },
            child: const Text('Подтвердить оплату'),
          ),
        ],
      ),
    );
    if (!mounted || receipt == null) return false;
    final uri = Uri.parse(
      '${AppConfig.baseUrl}/api/v1/staff/preorders/${item.id}/offline-receipt',
    );
    final body = jsonEncode({
      'amount_kopeks': amount,
      'receipt_reference': receipt,
    });
    var response = await http.post(
      uri,
      headers: await _headers(json: true),
      body: body,
    );
    if (response.statusCode == 401)
      response = await http.post(
        uri,
        headers: await _headers(json: true, forceRefresh: true),
        body: body,
      );
    if (response.statusCode != 200)
      throw Exception(_statusErrorMessage(response.statusCode, response.body));
    return mounted;
  }

  Future<void> _setStatus(
    _PreorderItem item,
    String status, {
    double? amountTotal,
    String? staffComment,
    int? prepareMinutes,
    bool acceptClientTime = false,
    bool resendTimeOffer = false,
    int? courierId,
    Map<String, dynamic>? handoff,
  }) async {
    if (_updating) return;
    if (status == 'completed' && _v4OfflineDelivery(item)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Офлайн-доставку завершает курьер после подтверждения оплаты.',
          ),
        ),
      );
      return;
    }

    setState(() {
      _updating = true;
      _error = null;
    });

    try {
      if (status == 'completed' && !await _v4ConfirmPickupTerminal(item))
        return;
      final payload = <String, dynamic>{'status': status, ...?handoff};
      if (prepareMinutes != null) payload['prepare_minutes'] = prepareMinutes;
      if (acceptClientTime) payload['accept_client_time'] = true;
      if (resendTimeOffer) payload['resend_time_offer'] = true;
      if (courierId != null) payload['courier_id'] = courierId;

      if (staffComment != null && staffComment.trim().isNotEmpty) {
        payload['staff_comment'] = staffComment.trim();
      }

      if (status == 'completed') {
        payload['amount_total'] = amountTotal;
      }

      final uri = Uri.parse(
        '${AppConfig.baseUrl}/api/v1/staff/preorders/${item.id}/status',
      );

      var response = await http.post(
        uri,
        headers: await _headers(json: true),
        body: jsonEncode(payload),
      );

      if (response.statusCode == 401 || response.statusCode == 403) {
        response = await http.post(
          uri,
          headers: await _headers(json: true, forceRefresh: true),
          body: jsonEncode(payload),
        );
      }

      if (response.statusCode != 200) {
        final detail = _statusErrorMessage(response.statusCode, response.body);
        await _load(silent: true);
        if (detail.toLowerCase().contains('отмен')) {
          unawaited(
            StaffCancellationAlerts.receive({
              'type': 'preorder_cancelled',
              'establishment_id': widget.establishmentId,
              'preorder_id': item.id,
            }, force: true),
          );
        }
        throw Exception(
          _statusErrorMessage(response.statusCode, response.body),
        );
      }

      if (status == 'cancelled') _cancelledByThisScreen.add(item.id.toString());
      await _load();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        final message = e.toString().replaceFirst('Exception: ', '').trim();
        _error = message.isEmpty ? 'Не удалось обновить статус' : message;
      });
    } finally {
      if (mounted) {
        setState(() {
          _updating = false;
        });
      }
    }
  }

  // FLOWRU_PREORDER_CANCEL_REASON_V2_20260909
  Future<void> _cancelPreorderWithReason(_PreorderItem item) async {
    if (_updating) return;

    final reason = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        const reasons = <String>[
          'Нет позиции в наличии',
          'Не успеваем приготовить',
          'Техническая проблема',
          'Заведение скоро закрывается',
          'Другая причина',
        ];

        return Container(
          margin: const EdgeInsets.all(10),
          padding: const EdgeInsets.fromLTRB(18, 10, 18, 18),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(26),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 42,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 16),
                  decoration: BoxDecoration(
                    color: _stroke,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
              Text(
                item.status == 'new'
                    ? 'Почему отказываем в заказе?'
                    : 'Почему отменяем заказ?',
                style: const TextStyle(
                  color: _ink,
                  fontSize: 18,
                  fontWeight: FontWeight.w900,
                ),
              ),
              const SizedBox(height: 5),
              const Text(
                'Причина сохранится в заказе.',
                style: TextStyle(
                  color: _soft,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 14),
              ...reasons.map(
                (value) => ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    value == 'Другая причина'
                        ? CupertinoIcons.pencil
                        : CupertinoIcons.xmark_circle_fill,
                    color: value == 'Другая причина' ? _soft : _red,
                    size: 20,
                  ),
                  title: Text(
                    value,
                    style: const TextStyle(
                      color: _ink,
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  trailing: const Icon(
                    CupertinoIcons.chevron_right,
                    color: _soft,
                    size: 15,
                  ),
                  onTap: () => Navigator.of(sheetContext).pop(value),
                ),
              ),
            ],
          ),
        );
      },
    );

    if (!mounted || reason == null) return;

    String finalReason = reason;

    if (reason == 'Другая причина') {
      final controller = TextEditingController();

      final customReason = await showDialog<String>(
        context: context,
        builder: (dialogContext) {
          return AlertDialog(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(22),
            ),
            title: const Text(
              'Причина отказа',
              style: TextStyle(fontWeight: FontWeight.w900),
            ),
            content: TextField(
              controller: controller,
              autofocus: true,
              maxLength: 160,
              maxLines: 3,
              decoration: const InputDecoration(hintText: 'Напишите причину'),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: const Text('Назад'),
              ),
              FilledButton(
                onPressed: () {
                  final value = controller.text.trim();
                  if (value.isNotEmpty) {
                    Navigator.of(dialogContext).pop(value);
                  }
                },
                child: const Text('Готово'),
              ),
            ],
          );
        },
      );

      controller.dispose();

      if (!mounted || customReason == null || customReason.trim().isEmpty) {
        return;
      }

      finalReason = customReason.trim();
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        title: Text(
          item.status == 'new' ? 'Отказать в заказе?' : 'Отменить заказ?',
          style: const TextStyle(fontWeight: FontWeight.w900),
        ),
        content: Text('Причина: $finalReason'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Назад'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: _red,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(item.status == 'new' ? 'Отказать' : 'Отменить'),
          ),
        ],
      ),
    );

    if (!mounted || confirmed != true) return;

    await _setStatus(item, 'cancelled', staffComment: finalReason);
  }

  List<_PreorderItem> get _activeItems {
    final result = _items
        .where(
          (e) =>
              e.status == 'new' || e.status == 'in_work' || e.status == 'ready',
        )
        .toList();

    result.sort((a, b) {
      int rank(String status) {
        if (status == 'new') return 1;
        if (status == 'in_work') return 2;
        if (status == 'ready') return 3;
        return 9;
      }

      final r = rank(a.status).compareTo(rank(b.status));
      if (r != 0) return r;
      return b.id.compareTo(a.id);
    });

    return result;
  }

  List<_PreorderItem> get _doneItems {
    final result = _items
        .where(
          (e) =>
              e.status == 'completed' ||
              e.status == 'cancelled' ||
              e.status == 'expired',
        )
        .toList();
    result.sort((a, b) => b.id.compareTo(a.id));
    return result;
  }

  int get _newCount => _items.where((e) => e.status == 'new').length;
  int get _inWorkCount => _items.where((e) => e.status == 'in_work').length;
  int get _readyCount => _items.where((e) => e.status == 'ready').length;

  String _statusText(String status) {
    switch (status) {
      case 'new':
        return 'Принять заказ';
      case 'in_work':
        return 'Готовится';
      case 'ready':
        return 'Готов';
      case 'completed':
        return 'Выдан';
      case 'cancelled':
        return 'Отменён';
      case 'expired':
        return 'Пропущен';
      default:
        return status;
    }
  }

  Color _statusColor(String status) {
    switch (status) {
      case 'new':
        return const Color(0xFFAF325F);
      case 'in_work':
        return const Color(0xFF6042AE);
      case 'ready':
        return const Color(0xFF00686D);
      case 'completed':
        return QueueStage.issued.ink;
      case 'cancelled':
        return _red;
      case 'expired':
        return _orange;
      default:
        return _soft;
    }
  }

  IconData _statusIcon(String status) {
    switch (status) {
      case 'new':
        return CupertinoIcons.bell_fill;
      case 'in_work':
        return CupertinoIcons.flame_fill;
      case 'ready':
        return CupertinoIcons.checkmark_seal_fill;
      case 'completed':
        return CupertinoIcons.archivebox_fill;
      case 'cancelled':
        return CupertinoIcons.xmark_circle_fill;
      case 'expired':
        return CupertinoIcons.exclamationmark_triangle_fill;
      default:
        return CupertinoIcons.bag_fill;
    }
  }

  // FLOWRU_PREORDERS_VISUAL_V3_20260909

  Widget _ambientBlob({required double size, required Color color}) {
    return IgnorePointer(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(
            colors: [
              color.withOpacity(0.19),
              color.withOpacity(0.055),
              color.withOpacity(0),
            ],
            stops: const [0, 0.48, 1],
          ),
        ),
      ),
    );
  }

  BoxDecoration _glassPanel({
    double radius = 28,
    Color? glow,
    double opacity = 0.76,
  }) {
    return BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          Colors.white.withOpacity(opacity),
          Colors.white.withOpacity(opacity * 0.76),
          const Color(0xFFF1FBFC).withOpacity(opacity * 0.67),
        ],
      ),
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(color: Colors.white.withOpacity(0.90), width: 1.15),
      boxShadow: [
        BoxShadow(
          color: _deep.withOpacity(0.055),
          blurRadius: 30,
          offset: const Offset(0, 13),
        ),
        if (glow != null)
          BoxShadow(
            color: glow.withOpacity(0.070),
            blurRadius: 34,
            spreadRadius: -8,
          ),
        BoxShadow(
          color: Colors.white.withOpacity(0.56),
          blurRadius: 4,
          offset: const Offset(0, -2),
        ),
      ],
    );
  }

  // FLOWRU_PREORDERS_PREMIUM_V4_20260909
  Widget _ambientOrb({
    required double size,
    required Color color,
    double opacity = 1,
  }) {
    return IgnorePointer(
      child: Opacity(
        opacity: opacity,
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: RadialGradient(
              colors: [
                color.withOpacity(0.22),
                color.withOpacity(0.07),
                color.withOpacity(0),
              ],
              stops: const [0, 0.46, 1],
            ),
          ),
        ),
      ),
    );
  }

  Widget _glassSurface({
    required Widget child,
    EdgeInsetsGeometry? padding,
    double radius = 28,
    Color glow = _mint,
    double glowStrength = 0.05,
    bool flat = false,
  }) {
    if (flat) {
      final edgeOpacity = (0.035 + glowStrength).clamp(0.045, 0.14).toDouble();

      return Container(
        padding: padding,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(radius),
          gradient: LinearGradient(
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
            colors: [
              glow.withOpacity(edgeOpacity),
              glow.withOpacity(edgeOpacity * 0.30),
              Colors.transparent,
            ],
            stops: const [0, 0.36, 1],
          ),
        ),
        child: child,
      );
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
        child: Container(
          padding: padding,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Colors.white.withOpacity(0.72),
                Colors.white.withOpacity(0.35),
                const Color(0xFFF0EEFF).withOpacity(0.48),
              ],
            ),
            borderRadius: BorderRadius.circular(radius),
            border: Border.all(
              color: Colors.white.withOpacity(0.92),
              width: 1.15,
            ),
            boxShadow: [
              BoxShadow(
                color: _deep.withOpacity(0.065),
                blurRadius: 30,
                offset: const Offset(0, 13),
              ),
              BoxShadow(
                color: glow.withOpacity(glowStrength),
                blurRadius: 30,
                spreadRadius: -8,
              ),
              BoxShadow(
                color: Colors.white.withOpacity(0.70),
                blurRadius: 4,
                offset: const Offset(0, -2),
              ),
            ],
          ),
          child: child,
        ),
      ),
    );
  }

  Widget _softIconTile({
    required IconData icon,
    required Color color,
    double size = 48,
  }) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [color.withOpacity(0.18), Colors.white.withOpacity(0.78)],
        ),
        borderRadius: BorderRadius.circular(size * 0.34),
        border: Border.all(color: Colors.white.withOpacity(0.86)),
        boxShadow: [
          BoxShadow(
            color: color.withOpacity(0.12),
            blurRadius: 15,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Icon(icon, color: color, size: size * 0.42),
    );
  }

  Widget _decorativeCube(Color color) {
    return Transform.rotate(
      angle: -0.10,
      child: Container(
        width: 72,
        height: 72,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Colors.white.withOpacity(0.98),
              color.withOpacity(0.15),
              color.withOpacity(0.06),
            ],
          ),
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: Colors.white.withOpacity(0.94), width: 1.4),
          boxShadow: [
            BoxShadow(
              color: color.withOpacity(0.19),
              blurRadius: 24,
              offset: const Offset(0, 12),
            ),
            BoxShadow(
              color: _deep.withOpacity(0.08),
              blurRadius: 18,
              offset: const Offset(8, 10),
            ),
          ],
        ),
        child: Center(
          child: Container(
            width: 35,
            height: 35,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [color, color.withOpacity(0.66)],
              ),
              borderRadius: BorderRadius.circular(13),
              boxShadow: [
                BoxShadow(color: color.withOpacity(0.22), blurRadius: 13),
              ],
            ),
            child: const Icon(
              Icons.check_rounded,
              color: Colors.white,
              size: 20,
            ),
          ),
        ),
      ),
    );
  }

  Widget _fadeIn({required Widget child, int delay = 0}) {
    return TweenAnimationBuilder<double>(
      duration: Duration(milliseconds: 430 + delay),
      tween: Tween(begin: 0, end: 1),
      curve: Curves.easeOutCubic,
      builder: (context, t, _) {
        return Opacity(
          opacity: t,
          child: Transform.translate(
            offset: Offset(0, 16 * (1 - t)),
            child: child,
          ),
        );
      },
      child: child,
    );
  }

  Widget _heroMetric(String label, int value, IconData icon) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
        decoration: BoxDecoration(
          color: Colors.white.withOpacity(0.15),
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: Colors.white.withOpacity(0.20)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: Colors.white.withOpacity(0.88), size: 18),
            const SizedBox(height: 9),
            Text(
              value.toString(),
              style: const TextStyle(
                color: Colors.white,
                fontSize: 27,
                height: 1,
                fontWeight: FontWeight.w900,
              ),
            ),
            const SizedBox(height: 5),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: Colors.white.withOpacity(0.82),
                fontSize: 11.5,
                fontWeight: FontWeight.w900,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sectionHeader(String title, String count) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 18, 2, 11),
      child: Row(
        children: [
          Container(
            width: 7,
            height: 28,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(99),
              gradient: const LinearGradient(
                colors: [
                  Color(0xFF1ECAD3),
                  Color(0xFF118EAF),
                  Color(0xFF0B4E73),
                ],
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              title,
              style: const TextStyle(
                color: _ink,
                fontSize: 22,
                fontWeight: FontWeight.w900,
                letterSpacing: -0.5,
              ),
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: _stroke),
            ),
            child: Text(
              count,
              style: const TextStyle(
                color: _soft,
                fontSize: 12.5,
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _infoLine({
    required IconData icon,
    required String label,
    required String value,
    required Color color,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
      decoration: BoxDecoration(
        color: color.withOpacity(0.08),
        borderRadius: BorderRadius.circular(17),
      ),
      child: Row(
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 7),
          Text(
            '$label: ',
            style: const TextStyle(
              color: _soft,
              fontSize: 12.2,
              fontWeight: FontWeight.w800,
            ),
          ),
          Expanded(
            child: Text(
              value.isEmpty ? '—' : value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: _ink,
                fontSize: 12.5,
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _pill({
    required IconData icon,
    required String text,
    required Color color,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      decoration: BoxDecoration(
        color: color.withOpacity(0.10),
        borderRadius: BorderRadius.circular(19),
        border: Border.all(color: color.withOpacity(0.20)),
      ),
      child: Row(
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: color,
                fontSize: 13,
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _paymentLine(_PreorderItem item) {
    final isCard = item.paymentMethod == 'card';
    final isCash = item.paymentMethod == 'cash';

    final color = isCard
        ? _blue
        : isCash
        ? _green
        : _soft;

    return _pill(icon: item.paymentIcon, text: item.paymentLabel, color: color);
  }

  Widget _accrualLine(_PreorderItem item) {
    final amount = item.amountTotal;
    final bonus = item.bonusAccrued;

    final parts = <String>[];
    if (amount != null && amount > 0) {
      parts.add('Чек ${_formatMoney(amount)} ₽');
    }
    if (bonus != null && bonus > 0) {
      parts.add('начислено ${_formatMoney(bonus)} баллов');
    }

    if (parts.isEmpty) return const SizedBox.shrink();

    return _pill(
      icon: CupertinoIcons.sparkles,
      text: parts.join(' • '),
      color: _green,
    );
  }

  Widget _actionButton({
    required String text,
    required Color color,
    required IconData icon,
    required VoidCallback? onTap,
  }) {
    return Expanded(
      child: SizedBox(
        height: 46,
        child: ElevatedButton.icon(
          onPressed: _updating ? null : onTap,
          icon: Icon(icon, size: 16),
          label: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis),
          style: ElevatedButton.styleFrom(
            backgroundColor: color,
            foregroundColor: Colors.white,
            disabledBackgroundColor: color.withOpacity(0.34),
            disabledForegroundColor: Colors.white.withOpacity(0.72),
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
            ),
            textStyle: const TextStyle(
              fontSize: 12.4,
              fontWeight: FontWeight.w900,
            ),
          ),
        ),
      ),
    );
  }

  List<String> _flowOrderLines(_PreorderItem item) {
    return item.orderText
        .split(RegExp(r'\r?\n'))
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .where((line) => !line.toLowerCase().startsWith('комментарий:'))
        .toList();
  }

  String? _flowOrderComment(_PreorderItem item) {
    for (final raw in item.orderText.split(RegExp(r'\r?\n'))) {
      final line = raw.trim();
      if (line.toLowerCase().startsWith('комментарий:')) {
        final colon = line.indexOf(':');
        if (colon >= 0 && colon + 1 < line.length) {
          final value = line.substring(colon + 1).trim();
          if (value.isNotEmpty) return value;
        }
      }
    }
    return null;
  }

  Widget _flowOrderContents(_PreorderItem item) {
    final lines = _flowOrderLines(item);
    final comment = _flowOrderComment(item);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (lines.isEmpty)
          const Text(
            'Состав заказа не указан',
            style: TextStyle(
              color: _soft,
              fontSize: 12.8,
              fontWeight: FontWeight.w700,
            ),
          )
        else
          Container(
            width: double.infinity,
            decoration: BoxDecoration(
              color: const Color(0xFFF7FAFB),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: _stroke.withOpacity(0.80)),
            ),
            child: Column(
              children: [
                for (int i = 0; i < lines.length; i++) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(11, 10, 11, 10),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          width: 23,
                          height: 23,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: _mint.withOpacity(0.09),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            '${i + 1}',
                            style: const TextStyle(
                              color: _deep,
                              fontSize: 10,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ),
                        const SizedBox(width: 9),
                        Expanded(
                          child: Text(
                            lines[i],
                            style: const TextStyle(
                              color: _ink,
                              fontSize: 13.2,
                              height: 1.3,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (i != lines.length - 1)
                    Divider(
                      height: 1,
                      indent: 43,
                      endIndent: 11,
                      color: _stroke.withOpacity(0.65),
                    ),
                ],
              ],
            ),
          ),
        if (comment != null) ...[
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
            decoration: BoxDecoration(
              color: _orange.withOpacity(0.07),
              borderRadius: BorderRadius.circular(15),
              border: Border.all(color: _orange.withOpacity(0.12)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(
                  CupertinoIcons.text_bubble_fill,
                  color: _orange,
                  size: 15,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    comment,
                    style: const TextStyle(
                      color: _ink,
                      fontSize: 12.2,
                      height: 1.3,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  // FLOWRU_PREORDERS_FLAT_V2_20260914

  String _staffMoney(double? value) {
    if (value == null) return '\u2014';

    if (value == value.roundToDouble()) {
      return '${value.toStringAsFixed(0)} \u20bd';
    }

    return '${value.toStringAsFixed(2)} \u20bd';
  }

  String _staffReadableOrderLine(String raw) {
    var value = raw.trim();
    if (value.isEmpty) return value;

    final dash = value.indexOf(' \u2014 ');

    if (dash > 0) {
      final left = value.substring(0, dash).trim();
      final right = value.substring(dash + 3).trim();

      final leftKey = left.toLowerCase().replaceAll('\u0451', '\u0435');
      final rightKey = right.toLowerCase().replaceAll('\u0451', '\u0435');

      if (leftKey.isNotEmpty && rightKey.startsWith(leftKey)) {
        value = right;
      }
    }

    final parts = value
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();

    if (parts.length <= 1) return value;

    final base = parts.first;
    final extras = <String>[];

    const syrupHints = <String>[
      '\u0432\u0438\u0448\u043d',
      '\u0432\u0430\u043d\u0438\u043b',
      '\u043a\u0430\u0440\u0430\u043c\u0435\u043b',
      '\u0444\u0443\u043d\u0434\u0443\u043a',
      '\u043e\u0440\u0435\u0445',
      '\u0448\u043e\u043a\u043e\u043b\u0430\u0434',
      '\u0430\u0439\u0440\u0438\u0448',
      '\u043c\u044f\u0442\u0430',
      '\u0433\u0440\u0443\u0448',
      '\u043c\u0430\u043b\u0438\u043d',
      '\u043a\u043b\u0443\u0431\u043d\u0438\u0447',
      '\u043c\u0430\u043d\u0433\u043e',
      '\u0440\u043e\u0437\u0430',
      '\u043a\u043e\u0440\u0438\u0446\u0430',
      '\u043b\u0430\u0432\u0430\u043d\u0434',
      '\u0442\u0430\u0440\u0445\u0443\u043d',
      '\u044f\u0431\u043b\u043e\u043a',
      '\u043a\u043e\u043a\u043e\u0441',
    ];

    for (final extraRaw in parts.skip(1)) {
      final extra = extraRaw.trim();
      final lower = extra.toLowerCase().replaceAll('\u0451', '\u0435');

      if (lower.startsWith('\u0441\u0438\u0440\u043e\u043f')) {
        final clean = extra.replaceFirst(
          RegExp(
            r'^\u0441\u0438\u0440\u043e\u043f\s*:?\s*',
            caseSensitive: false,
            unicode: true,
          ),
          '',
        );

        extras.add('\u0421\u0438\u0440\u043e\u043f: $clean');
        continue;
      }

      if (lower.contains('\u0440\u0430\u0441\u0442\u0438\u0442\u0435\u043b') ||
          lower.contains('\u0430\u043b\u044c\u0442.') ||
          lower.contains('\u043c\u043e\u043b\u043e\u043a\u043e')) {
        extras.add(
          lower.startsWith('\u043c\u043e\u043b\u043e\u043a\u043e')
              ? extra
              : '\u041c\u043e\u043b\u043e\u043a\u043e: $extra',
        );
        continue;
      }

      if (syrupHints.any(lower.contains)) {
        extras.add('\u0421\u0438\u0440\u043e\u043f: $extra');
        continue;
      }

      extras.add('\u0414\u043e\u0431\u0430\u0432\u043a\u0430: $extra');
    }

    return '$base  \u2022  ${extras.join('  \u2022  ')}';
  }

  List<TicketLine> _composition(_PreorderItem item) {
    final raw = item.details['items'];
    if (raw is List) {
      final result = <TicketLine>[];
      for (final i in raw.whereType<Map>()) {
        final name = '${i['name'] ?? ''}'.trim();
        if (name.isEmpty) continue;
        final mods = i['modifiers'];
        final extra = [
          if ('${i['variant_name'] ?? ''}'.trim().isNotEmpty)
            '${i['variant_name']}',
          if (mods is List)
            ...mods
                .whereType<Map>()
                .map((m) => '${m['name'] ?? m['option_name'] ?? ''}')
                .where((s) => s.isNotEmpty),
        ];
        result.add(
          TicketLine(
            int.tryParse('${i['quantity'] ?? 1}'),
            name,
            extra.join(' · '),
          ),
        );
      }
      if (result.isNotEmpty) return result;
    }
    return _flowOrderLines(item)
        .where(
          (s) => !RegExp(
            r'^(ДОСТАВКА|САМОВЫВОЗ|\[TEST|Квартира:|Подъезд:|Этаж:|Доставка:|Курьеру:)',
            caseSensitive: false,
          ).hasMatch(s),
        )
        .map((s) => TicketLine.legacy(_staffReadableOrderLine(s)))
        .toList();
  }

  Widget _recipeLine(TicketLine line) => QueuePortion(line: line);

  Future<int?> _chooseCourier(_PreorderItem item) async {
    final uri = Uri.parse(
      '${AppConfig.baseUrl}/api/v1/staff/delivery-couriers?establishment_id=${widget.establishmentId}',
    );
    var response = await http.get(uri, headers: await _headers());
    if (response.statusCode == 401 || response.statusCode == 403)
      response = await http.get(
        uri,
        headers: await _headers(forceRefresh: true),
      );
    if (response.statusCode != 200)
      throw Exception(_statusErrorMessage(response.statusCode, response.body));
    final data = jsonDecode(response.body) as Map<String, dynamic>;
    final couriers = (data['items'] as List? ?? []).whereType<Map>().toList();
    if (!mounted) return null;
    return showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Кто доставит заказ?'),
        content: SizedBox(
          width: 360,
          child: couriers.isEmpty
              ? const Text(
                  'Нет подключённых курьеров. Добавьте курьера в настройках доставки и выполните вход в его приложение.',
                )
              : ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 360),
                  child: ListView(
                    shrinkWrap: true,
                    children: couriers
                        .map(
                          (c) => ListTile(
                            leading: const Icon(Icons.delivery_dining_rounded),
                            title: Text('${c['name']}'),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: () =>
                                Navigator.pop(ctx, int.tryParse('${c['id']}')),
                          ),
                        )
                        .toList(),
                  ),
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Назад'),
          ),
        ],
      ),
    );
  }

  // FLOWRU V4 preorder payment pilot
  bool _v4OfflineDelivery(_PreorderItem item) =>
      item.establishmentId == 2 &&
      item.isDelivery &&
      item.details['offline_settlement'] is Map;

  String? _v4PaymentSummary(_PreorderItem item) {
    if (!_v4OfflineDelivery(item)) return null;
    final s = item.details['offline_settlement'] as Map;
    final method = s['method'];
    if (method != 'cash' && method != 'terminal')
      return 'Способ оплаты не определён';
    String money(dynamic value) =>
        value is num ? '${(value / 100).toStringAsFixed(2)} ₽' : '—';
    final parts = <String>[
      method == 'terminal' ? 'Терминал курьера' : 'Наличными курьеру',
      if (s['collected'] == true)
        'Оплата подтверждена'
      else if (item.status == 'cancelled' || item.status == 'expired')
        'Заказ закрыт'
      else
        'К получению: ${money(s['amount_kopeks'])}',
      if (method == 'cash' && s['tendered_kopeks'] != null)
        'Купюра: ${money(s['tendered_kopeks'])} · Сдача: ${money(s['change_kopeks'])}',
    ];
    return parts.join(' · ');
  }

  Future<void> _changeCourier(_PreorderItem item) async {
    if (_updating) return;
    try {
      final courier = await _chooseCourier(item);
      if (courier == null || !mounted) return;
      setState(() => _updating = true);
      final uri = Uri.parse(
        _v4OfflineDelivery(item)
            ? '${AppConfig.baseUrl}/api/v1/staff/offline-deliveries/${item.details['payment_id']}/assign'
            : '${AppConfig.baseUrl}/api/v1/staff/deliveries/${item.details['payment_id']}/assign',
      );
      var response = await http.post(
        uri,
        headers: await _headers(json: true),
        body: jsonEncode({'courier_id': courier}),
      );
      if (response.statusCode == 401 || response.statusCode == 403)
        response = await http.post(
          uri,
          headers: await _headers(json: true, forceRefresh: true),
          body: jsonEncode({'courier_id': courier}),
        );
      if (response.statusCode != 200)
        throw Exception(
          _statusErrorMessage(response.statusCode, response.body),
        );
      await _load(silent: true);
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))),
        );
    } finally {
      if (mounted) setState(() => _updating = false);
    }
  }

  Future<void> _showOrderDetails(_PreorderItem item) async {
    final lines = _composition(item);
    final comment = _flowOrderComment(item)?.trim();
    final data = item.details;
    final payment = staffOrderPaymentDisplay(data);
    final v4Payment = _v4PaymentSummary(item);
    final points = num.tryParse('${data['redeem_points']}')?.toInt() ?? 0;
    final discount = num.tryParse('${data['discount_kopeks']}');
    final paymentInk = payment.confirmed ? const Color(0xff126354) : _soft;
    final address = data['delivery_address'];
    final addressText = (address is Map ? address['address'] : address)
        ?.toString()
        .trim();
    final addressDetails = [
      if ('${data['apartment'] ?? ''}'.isNotEmpty)
        'Квартира ${data['apartment']}',
      if ('${data['entrance'] ?? ''}'.isNotEmpty) 'Подъезд ${data['entrance']}',
      if ('${data['floor'] ?? ''}'.isNotEmpty) 'Этаж ${data['floor']}',
    ].join(' · ');
    final customer = [
      item.clientName.trim(),
      item.clientPhone.trim(),
    ].where((value) => value.isNotEmpty).join(' · ');
    final canSpend = !_updating && item.clientId != null;
    final radius = BorderRadius.circular(28);

    await showDialog<void>(
      context: context,
      barrierColor: const Color(0x420D253B),
      builder: (dialogContext) => Dialog(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 22),
        alignment: Alignment.bottomCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 480,
            maxHeight: MediaQuery.sizeOf(dialogContext).height * .82,
          ),
          child: ClipRRect(
            borderRadius: radius,
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
              child: Material(
                color: Colors.transparent,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: radius,
                    border: Border.all(color: const Color(0xEEFFFFFF)),
                    gradient: const LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [Color(0xFFFFFFFF), Color(0xFFF7F7F3)],
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(19, 12, 13, 16),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                'Заказ №${item.id}',
                                style: const TextStyle(
                                  color: _ink,
                                  fontSize: 22,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: -.5,
                                ),
                              ),
                            ),
                            IconButton(
                              tooltip: 'Закрыть',
                              onPressed: () => Navigator.pop(dialogContext),
                              icon: const Icon(CupertinoIcons.xmark, size: 18),
                              style: IconButton.styleFrom(
                                backgroundColor: const Color(0xA6FFFFFF),
                                foregroundColor: _ink,
                                minimumSize: const Size.square(44),
                              ),
                            ),
                          ],
                        ),
                        Flexible(
                          child: SingleChildScrollView(
                            padding: const EdgeInsets.only(top: 10, right: 6),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Wrap(
                                  alignment: WrapAlignment.spaceBetween,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  spacing: 12,
                                  runSpacing: 4,
                                  children: [
                                    Text(
                                      _statusText(item.status),
                                      style: const TextStyle(
                                        color: _soft,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    Text(
                                      _staffMoney(item.amountTotal),
                                      style: const TextStyle(
                                        color: _ink,
                                        fontSize: 24,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ],
                                ),
                                const Divider(
                                  height: 24,
                                  color: Color(0x24516D85),
                                ),
                                Row(
                                  children: [
                                    Icon(
                                      payment.cash
                                          ? Icons.payments_outlined
                                          : Icons.receipt_outlined,
                                      size: 18,
                                      color: paymentInk,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        v4Payment ?? payment.label,
                                        style: TextStyle(
                                          color: paymentInk,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                if (points > 0 &&
                                    item.status != 'cancelled') ...[
                                  const SizedBox(height: 4),
                                  Padding(
                                    padding: const EdgeInsets.only(left: 26),
                                    child: Text(
                                      '${payment.confirmed ? 'Списано баллов' : 'Баллы в заказе'} · $points'
                                      '${discount != null && discount > 0 ? ' (−${_staffMoney(discount.toDouble() / 100)})' : ''}',
                                      style: const TextStyle(color: _soft),
                                    ),
                                  ),
                                ],
                                const Divider(
                                  height: 26,
                                  color: Color(0x24516D85),
                                ),
                                const Text(
                                  'Состав заказа',
                                  style: TextStyle(
                                    color: _soft,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(height: 5),
                                if (lines.isEmpty)
                                  const Text('Состав не указан'),
                                ...lines.map(_recipeLine),
                                if (comment != null && comment.isNotEmpty)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 6),
                                    child: Text('Пожелания · $comment'),
                                  ),
                                const Divider(
                                  height: 26,
                                  color: Color(0x24516D85),
                                ),
                                Row(
                                  children: [
                                    Icon(
                                      item.isDelivery
                                          ? Icons.delivery_dining_rounded
                                          : Icons.storefront_outlined,
                                      color: _soft,
                                      size: 18,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        item.isDelivery
                                            ? 'Доставка'
                                            : 'Самовывоз',
                                        style: const TextStyle(
                                          color: _ink,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                if (item.isDelivery) ...[
                                  if (addressText?.isNotEmpty == true)
                                    Text(
                                      addressText!,
                                      style: const TextStyle(color: _ink),
                                    ),
                                  if (addressDetails.isNotEmpty)
                                    Text(
                                      addressDetails,
                                      style: const TextStyle(color: _soft),
                                    ),
                                  if ('${data['delivery_note'] ?? ''}'
                                      .isNotEmpty)
                                    Text('${data['delivery_note']}'),
                                  Text(
                                    data['courier_name'] == null
                                        ? 'Курьер не назначен'
                                        : 'Курьер · ${data['courier_name']}',
                                    style: const TextStyle(color: _soft),
                                  ),
                                ],
                                if (customer.isNotEmpty)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 6),
                                    child: Text(
                                      customer,
                                      style: const TextStyle(color: _soft),
                                    ),
                                  ),
                                if ((item.clientPoints ?? 0) > 0)
                                  Align(
                                    alignment: Alignment.centerLeft,
                                    child: TextButton(
                                      onPressed: canSpend
                                          ? () {
                                              Navigator.pop(dialogContext);
                                              _openClientSpend(item);
                                            }
                                          : null,
                                      child: Text(
                                        'Баланс клиента · ${item.clientPoints} баллов',
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _orderCard(_PreorderItem item) {
    final d = item.details;
    final delivery = item.isDelivery;
    final onWay = d['delivery_phase'] == 'on_way';
    final deadline = onWay
        ? _parseLocalDate(d['estimated_delivery_to']?.toString())
        : _deadlineOf(item);
    final timing = ticketTime(
      status: item.status,
      onWay: onWay,
      waiting: d['time_offer'] is Map,
      now: DateTime.now(),
      deadline: deadline,
      readyAt: _parseLocalDate(d['ready_at']?.toString()),
    );
    final action = d['time_offer'] is Map
        ? 'Изменить время'
        : item.status == 'new'
        ? 'Принять'
        : item.status == 'in_work'
        ? 'Отметить готовым'
        : delivery
        ? (d['courier_id'] == null ? 'Назначить курьера' : 'Сменить курьера')
        : 'Выдать';
    final state = d['time_offer'] is Map
        ? 'Ожидает подтверждения клиента'
        : onWay
        ? 'У курьера · в пути'
        : delivery && item.status == 'ready'
        ? 'Готов · ожидает курьера'
        : _statusText(item.status);
    final stage = d['time_offer'] is Map
        ? QueueStage.waiting
        : QueueStage.values.firstWhere((s) => s.code == item.status);
    final v4Payment = _v4PaymentSummary(item);
    final ticket = QueueTicket(
      id: item.id,
      stage: stage,
      state: state,
      channel: delivery ? 'Доставка' : 'Самовывоз',
      slot: deadline == null
          ? item.pickupLabel
          : TimeOfDay.fromDateTime(deadline).format(context),
      cookingDeadline: d['time_offer'] is Map ? null : deadline,
      timing:
          timing ??
          (item.status == 'in_work' && deadline == null
              ? 'Время готовности не задано'
              : null),
      total: item.amountTotal == null ? null : _staffMoney(item.amountTotal),
      lines: _composition(item),
      details: () => _showOrderDetails(item),
      courier: delivery ? d['courier_name']?.toString() : null,
      action: action,
      showActions: !onWay,
      proceed: _updating
          ? null
          : () {
              if (item.status == 'new') {
                _acceptWithPrepareTime(item);
              } else if (item.status == 'in_work') {
                _setStatus(item, 'ready');
              } else if (delivery) {
                _changeCourier(item);
              } else {
                _completePreorder(item);
              }
            },
      cancelLabel: item.status == 'new' ? 'Отказать' : 'Отменить',
      cancel: _updating ? null : () => _cancelPreorderWithReason(item),
    );
    if (v4Payment == null && d['time_offer'] is! Map) return ticket;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (d['time_offer'] is Map)
          TextButton.icon(
            onPressed: _updating
                ? null
                : () => _acceptWithPrepareTime(item, resend: true),
            icon: const Icon(Icons.notifications_active_outlined),
            label: const Text('Повторно предложить время'),
          ),
        if (v4Payment != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
            child: Text(
              v4Payment,
              style: const TextStyle(color: _ink, fontWeight: FontWeight.w600),
            ),
          ),
        ticket,
      ],
    );
  }

  Widget _doneRow(_PreorderItem item) {
    final statusColor = _statusColor(item.status);

    final lines = _flowOrderLines(
      item,
    ).map(_staffReadableOrderLine).where((e) => e.trim().isNotEmpty).toList();

    return Container(
      padding: const EdgeInsets.fromLTRB(8, 10, 5, 10),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            statusColor.withOpacity(0.07),
            statusColor.withOpacity(0.018),
            Colors.transparent,
          ],
          stops: const [0, 0.42, 1],
        ),
        border: Border(
          bottom: BorderSide(color: _stroke.withOpacity(0.40), width: 0.8),
        ),
      ),
      child: Row(
        children: [
          Icon(_statusIcon(item.status), color: statusColor, size: 17),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.clientName.trim().isEmpty
                      ? _statusText(item.status)
                      : item.clientName.trim(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: _ink,
                    fontSize: 12.4,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  item.status == 'cancelled'
                      ? 'Заказ отменён · ${lines.isEmpty ? item.doneCompactTitle : lines.first}'
                      : (lines.isEmpty ? item.doneCompactTitle : lines.first),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: _soft,
                    fontSize: 10.5,
                    height: 1.2,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(
            item.createdLabel,
            style: const TextStyle(
              color: _soft,
              fontSize: 10.5,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }

  DateTime? _parseLocalDate(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      return DateTime.parse(raw).toLocal();
    } catch (_) {
      return null;
    }
  }

  DateTime? _deadlineOf(_PreorderItem item) {
    final pickupAt = _parseLocalDate(item.pickupAt);
    if (pickupAt != null) return pickupAt;

    final createdAt = _parseLocalDate(item.createdAt);
    final minutes = item.pickupMinutes ?? 0;
    if (createdAt == null || minutes <= 0) return null;

    return createdAt.add(Duration(minutes: minutes));
  }

  int? _minutesLeft(_PreorderItem item) {
    final deadline = _deadlineOf(item);
    if (deadline == null) return null;
    return deadline.difference(DateTime.now()).inMinutes;
  }

  Widget _ordersList(List<_PreorderItem> items) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final item in items)
        Padding(
          key: ValueKey(item.id),
          padding: const EdgeInsets.only(bottom: 10),
          child: _orderCard(item),
        ),
    ],
  );

  Widget _emptyState() {
    return _glassSurface(
      radius: 25,
      glow: _mint,
      glowStrength: 0.025,
      padding: const EdgeInsets.fromLTRB(17, 18, 17, 18),
      child: Row(
        children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFFE8FBFA), Color(0xFFD8F4F5)],
              ),
              borderRadius: BorderRadius.circular(18),
              boxShadow: [
                BoxShadow(
                  color: _mint.withOpacity(0.10),
                  blurRadius: 15,
                  offset: const Offset(0, 7),
                ),
              ],
            ),
            child: const Icon(CupertinoIcons.tray, color: _deep, size: 22),
          ),
          const SizedBox(width: 13),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Активных предзаказов нет',
                  style: TextStyle(
                    color: _ink,
                    fontSize: 15.5,
                    fontWeight: FontWeight.w900,
                    letterSpacing: -0.20,
                  ),
                ),
                SizedBox(height: 5),
                Text(
                  'Новый заказ сразу появится здесь и подсветит вкладку «Заказы».',
                  style: TextStyle(
                    color: _soft,
                    fontSize: 11.1,
                    height: 1.35,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _errorBanner() {
    if (_error == null) return const SizedBox.shrink();

    return Container(
      padding: const EdgeInsets.all(14),
      margin: const EdgeInsets.only(top: 14),
      decoration: BoxDecoration(
        color: _red.withOpacity(0.09),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: _red.withOpacity(0.20)),
      ),
      child: Row(
        children: [
          const Icon(
            CupertinoIcons.exclamationmark_triangle_fill,
            color: _red,
            size: 19,
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              _error!,
              style: const TextStyle(
                color: _red,
                fontWeight: FontWeight.w800,
                height: 1.25,
              ),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _availabilityContent() {
    if (_catalogLoading && !_catalogLoaded) {
      return [
        const SizedBox(height: 90),
        const Center(child: CupertinoActivityIndicator(radius: 15)),
      ];
    }

    if (_catalogError != null && !_catalogLoaded) {
      return [_availabilityErrorCard()];
    }

    if (_catalogItems.isEmpty) {
      return [_availabilityEmptyCard()];
    }

    final availableCount = _catalogItems
        .where((item) => item.isAvailable)
        .length;
    final stopCount = _catalogItems.length - availableCount;
    final categories = <String, int>{};

    for (final item in _catalogItems) {
      final raw = item.category.trim();
      final category = raw.isEmpty ? 'Без категории' : raw;
      categories[category] = (categories[category] ?? 0) + 1;
    }

    if (_catalogCategory != '__all__' &&
        !categories.containsKey(_catalogCategory)) {
      _catalogCategory = '__all__';
    }

    final query = _catalogQuery.trim().toLowerCase();
    final visibleItems = _catalogItems.where((item) {
      final rawCategory = item.category.trim();
      final category = rawCategory.isEmpty ? 'Без категории' : rawCategory;
      final categoryOk =
          _catalogCategory == '__all__' || category == _catalogCategory;
      final queryOk = query.isEmpty || item.name.toLowerCase().contains(query);
      return categoryOk && queryOk && (!_catalogStopOnly || !item.isAvailable);
    }).toList();

    return [
      _availabilityHero(availableCount: availableCount, stopCount: stopCount),
      const SizedBox(height: 14),
      _availabilityCategoryBar(categories),
      const SizedBox(height: 10),
      _availabilitySearch(),
      if (_catalogError != null) _availabilityErrorCard(compact: true),
      Padding(
        padding: const EdgeInsets.fromLTRB(3, 18, 3, 9),
        child: Row(
          children: [
            Expanded(
              child: Text(
                _catalogStopOnly
                    ? 'В стопе'
                    : _catalogCategory == '__all__'
                    ? 'Все позиции'
                    : _catalogCategory,
                style: const TextStyle(
                  color: _ink,
                  fontSize: 17.5,
                  fontWeight: FontWeight.w900,
                  letterSpacing: -0.35,
                ),
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: Colors.white.withOpacity(0.64),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: Colors.white.withOpacity(0.84)),
              ),
              child: Text(
                '${visibleItems.length}',
                style: const TextStyle(
                  color: _soft,
                  fontSize: 10.8,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
          ],
        ),
      ),
      if (visibleItems.isEmpty)
        Container(
          padding: const EdgeInsets.symmetric(vertical: 34),
          alignment: Alignment.center,
          child: const Text(
            'Ничего не найдено',
            style: TextStyle(
              color: _soft,
              fontSize: 12,
              fontWeight: FontWeight.w800,
            ),
          ),
        )
      else ...[
        for (int i = 0; i < visibleItems.length; i++)
          _fadeIn(
            delay: i.clamp(0, 5) * 30,
            child: _availabilityItemCard(visibleItems[i]),
          ),
      ],
      const SizedBox(height: 18),
    ];
  }

  Widget _availabilityCategoryBar(Map<String, int> categories) {
    Widget chip({
      required String key,
      required String label,
      required int count,
    }) {
      final selected = _catalogCategory == key;
      return Padding(
        padding: const EdgeInsets.only(right: 8),
        child: GestureDetector(
          onTap: () => setState(() => _catalogCategory = key),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 280),
            curve: Curves.easeOutCubic,
            height: 46,
            padding: const EdgeInsets.symmetric(horizontal: 13),
            decoration: BoxDecoration(
              gradient: selected
                  ? const LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [Color(0xFF20C9C5), Color(0xFF0BAEBB)],
                    )
                  : LinearGradient(
                      colors: [
                        Colors.white.withOpacity(0.86),
                        Colors.white.withOpacity(0.58),
                      ],
                    ),
              borderRadius: BorderRadius.circular(17),
              border: Border.all(
                color: selected
                    ? _mint.withOpacity(0.25)
                    : Colors.white.withOpacity(0.90),
              ),
              boxShadow: [
                BoxShadow(
                  color: selected
                      ? _mint.withOpacity(0.18)
                      : _deep.withOpacity(0.045),
                  blurRadius: selected ? 18 : 12,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    color: selected ? Colors.white : _ink,
                    fontSize: 12.1,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(width: 7),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: selected
                        ? Colors.white.withOpacity(0.20)
                        : _mint.withOpacity(0.08),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '$count',
                    style: TextStyle(
                      color: selected ? Colors.white : _mint,
                      fontSize: 9.7,
                      height: 1,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final chips = <Widget>[
      chip(key: '__all__', label: 'Все', count: _catalogItems.length),
    ];

    for (final entry in categories.entries) {
      chips.add(chip(key: entry.key, label: entry.key, count: entry.value));
    }

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      physics: const BouncingScrollPhysics(),
      child: Row(children: chips),
    );
  }

  Widget _availabilitySearch() => TextField(
    controller: _catalogSearchController,
    onChanged: (value) => setState(() => _catalogQuery = value),
    decoration: InputDecoration(
      hintText: 'Поиск по меню',
      prefixIcon: const Icon(Icons.search_rounded),
      filled: true,
      fillColor: Colors.white,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: Color(0xffDFE5DB)),
      ),
    ),
  );

  Widget _availabilityHero({
    required int availableCount,
    required int stopCount,
  }) {
    return Wrap(
      spacing: 8,
      runSpacing: 6,
      children: [
        for (final stopped in [false, true])
          ChoiceChip(
            selected: _catalogStopOnly == stopped,
            selectedColor: stopped
                ? const Color(0xffFFE7EB)
                : const Color(0xffDBF6FF),
            labelStyle: TextStyle(
              color: stopped
                  ? const Color(0xff9C2143)
                  : const Color(0xff114B76),
              fontWeight: FontWeight.w700,
            ),
            checkmarkColor: stopped
                ? const Color(0xff9C2143)
                : const Color(0xff114B76),
            shape: const StadiumBorder(),
            side: const BorderSide(color: Colors.white),
            backgroundColor: Colors.white,
            label: Text(
              stopped
                  ? 'Стоп-лист · $stopCount'
                  : 'Всё меню · ${availableCount + stopCount}',
            ),
            onSelected: (_) => setState(() => _catalogStopOnly = stopped),
          ),
      ],
    );
  }

  Widget _availabilityItemCard(_StaffCatalogItem item) {
    final updating = _catalogUpdatingIds.contains(item.id);
    final available = item.isAvailable;

    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: StaffSurface(
        tone: available ? StaffTone.available : StaffTone.stopped,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.name,
                      style: const TextStyle(
                        color: queueInk,
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      available ? 'В наличии' : 'Стоп-лист',
                      style: TextStyle(
                        color: available
                            ? const Color(0xff226454)
                            : const Color(0xffA82442),
                      ),
                    ),
                  ],
                ),
              ),
              if (updating) const CupertinoActivityIndicator(),
              CupertinoSwitch(
                value: available,
                activeTrackColor: const Color(0xff008B83),
                onChanged: updating
                    ? null
                    : (value) => _setCatalogAvailability(item, value),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _availabilityErrorCard({bool compact = false}) {
    final message =
        _catalogError ??
        '\u041d\u0435 \u0443\u0434\u0430\u043b\u043e\u0441\u044c \u0437\u0430\u0433\u0440\u0443\u0437\u0438\u0442\u044c \u0434\u0430\u043d\u043d\u044b\u0435';

    return Container(
      margin: EdgeInsets.only(top: compact ? 11 : 22, bottom: compact ? 0 : 8),
      padding: const EdgeInsets.fromLTRB(14, 13, 12, 13),
      decoration: BoxDecoration(
        color: _red.withOpacity(0.065),
        borderRadius: BorderRadius.circular(17),
        border: Border.all(color: _red.withOpacity(0.12)),
      ),
      child: Row(
        children: [
          Icon(
            CupertinoIcons.exclamationmark_circle_fill,
            color: _red.withOpacity(0.92),
            size: 18,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: const TextStyle(
                color: _soft,
                fontSize: 11.8,
                height: 1.3,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: '\u041f\u043e\u0432\u0442\u043e\u0440\u0438\u0442\u044c',
            onPressed: _catalogLoading ? null : _loadCatalog,
            icon: const Icon(CupertinoIcons.refresh, size: 17, color: _mint),
          ),
        ],
      ),
    );
  }

  Widget _availabilityEmptyCard() {
    return _glassSurface(
      radius: 25,
      glow: _mint,
      glowStrength: 0.03,
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 23),
      child: const Column(
        children: [
          Icon(CupertinoIcons.square_list, color: _mint, size: 28),
          SizedBox(height: 11),
          Text(
            'Каталог пуст',
            style: TextStyle(
              color: _ink,
              fontSize: 16,
              fontWeight: FontWeight.w900,
            ),
          ),
          SizedBox(height: 5),
          Text(
            'Позиции добавляются в админке Flowru',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: _soft,
              fontSize: 11.7,
              height: 1.3,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final inventory = _preorderSection == 1;
    final history = !inventory && _filter == QueueStage.issued;
    final sections = {
      QueueStage.fresh: 'Новые',
      QueueStage.waiting: 'Ожидают клиента',
      QueueStage.work: 'Готовятся',
      QueueStage.ready: 'Готовые',
    };
    final orders = {
      for (final stage in sections.keys)
        stage: _activeItems
            .where(
              (item) =>
                  (item.status == 'new' && item.details['time_offer'] is Map
                      ? 'awaiting_customer'
                      : item.status) ==
                  stage.code,
            )
            .toList(),
    };
    final activeCount = orders.values.fold(
      0,
      (count, items) => count + items.length,
    );
    final title = inventory
        ? 'Наличие'
        : history
        ? 'История заказов'
        : 'Заказы';
    final refresh = inventory ? _loadCatalog : () => _load();

    return Scaffold(
      backgroundColor: const Color(0xffEEF4FF),
      body: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xffE7EFFF), Color(0xffF3F0FF), Color(0xffE2FAF6)],
          ),
        ),
        child: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                    child: Row(
                      children: [
                        IconButton(
                          tooltip: 'Назад',
                          onPressed: () => Navigator.of(context).maybePop(),
                          icon: const Icon(Icons.arrow_back_rounded),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            widget.establishmentName,
                            style: const TextStyle(
                              color: Color(0xff586059),
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Обновить',
                          onPressed: refresh,
                          icon: const Icon(Icons.refresh_rounded),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 2, 20, 10),
                    child: Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 9,
                      runSpacing: 4,
                      children: [
                        for (final entry in [
                          (
                            label: 'Заказы',
                            icon: Icons.receipt_long_outlined,
                            selected: !inventory && !history,
                            index: 0,
                          ),
                          (
                            label: 'История',
                            icon: Icons.history_rounded,
                            selected: history,
                            index: 1,
                          ),
                          (
                            label: 'Наличие',
                            icon: Icons.inventory_2_outlined,
                            selected: inventory,
                            index: 2,
                          ),
                        ])
                          TextButton.icon(
                            onPressed: () {
                              setState(
                                () => _filter = entry.index == 1
                                    ? QueueStage.issued
                                    : null,
                              );
                              _selectPreorderSection(entry.index == 2 ? 1 : 0);
                            },
                            icon: Icon(entry.icon, size: 16),
                            label: Text(entry.label),
                            style: TextButton.styleFrom(
                              backgroundColor: entry.selected
                                  ? const Color(0xffEEF0F8)
                                  : Colors.transparent,
                              foregroundColor: entry.selected
                                  ? const Color(0xff344578)
                                  : const Color(0xff535969),
                              minimumSize: const Size(0, 44),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const Divider(height: 1, color: Color(0xffE1E5DD)),
                  Expanded(
                    child: RefreshIndicator(
                      onRefresh: refresh,
                      child: ListView(
                        key: ValueKey(title),
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.fromLTRB(20, 22, 20, 36),
                        children: [
                          Text(
                            title,
                            style: const TextStyle(
                              color: Color(0xff252721),
                              fontSize: 34,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -1.2,
                            ),
                          ),
                          if (!inventory && _pollFailed && _error == null)
                            Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: Wrap(
                                crossAxisAlignment: WrapCrossAlignment.center,
                                spacing: 8,
                                children: [
                                  Text(
                                    _items.isEmpty
                                        ? 'Очередь недоступна'
                                        : 'Показаны последние загруженные заказы',
                                    style: const TextStyle(
                                      color: Color(0xff785228),
                                    ),
                                  ),
                                  TextButton(
                                    onPressed: () => _load(),
                                    child: const Text('Обновить'),
                                  ),
                                ],
                              ),
                            ),
                          if (!inventory && !history) ...[
                            const SizedBox(height: 12),
                            Wrap(
                              alignment: WrapAlignment.center,
                              spacing: 7,
                              runSpacing: 5,
                              children: [
                                for (final entry in sections.entries)
                                  ChoiceChip(
                                    showCheckmark: false,
                                    shape: const StadiumBorder(),
                                    side: BorderSide(
                                      color: queueStageColor(entry.key)
                                          .withValues(
                                            alpha: _filter == entry.key
                                                ? .45
                                                : .13,
                                          ),
                                    ),
                                    backgroundColor: queueStageColor(
                                      entry.key,
                                    ).withValues(alpha: .055),
                                    selectedColor: queueStageColor(
                                      entry.key,
                                    ).withValues(alpha: .14),
                                    labelStyle: TextStyle(
                                      color: queueStageColor(entry.key),
                                      fontWeight: FontWeight.w700,
                                    ),
                                    selected: _filter == entry.key,
                                    avatar: Icon(
                                      entry.key.icon,
                                      size: 16,
                                      color: queueStageColor(entry.key),
                                    ),
                                    label: Text(
                                      '${entry.value} · ${orders[entry.key]!.length}',
                                    ),
                                    onSelected: (selected) => setState(
                                      () =>
                                          _filter = selected ? entry.key : null,
                                    ),
                                  ),
                              ],
                            ),
                          ],
                          const SizedBox(height: 14),
                          if (inventory)
                            ..._availabilityContent()
                          else if (_loading)
                            const Center(child: CupertinoActivityIndicator())
                          else ...[
                            _errorBanner(),
                            if (history) ...[
                              if (_doneItems.isEmpty)
                                const Text('История пока пуста'),
                              for (final item in _doneItems)
                                QueueHistory(
                                  id: item.id,
                                  status: item.status,
                                  label: _statusText(item.status),
                                  name: item.clientName,
                                  amount: _staffMoney(item.amountTotal),
                                  onTap: () => _showOrderDetails(item),
                                ),
                            ] else ...[
                              if (activeCount == 0 &&
                                  _error == null &&
                                  !_pollFailed)
                                const Text('Активных заказов пока нет')
                              else if (_filter != null &&
                                  orders[_filter]?.isEmpty == true)
                                const Text('В этой очереди пока нет заказов'),
                              for (final entry in sections.entries)
                                if ((_filter == null || _filter == entry.key) &&
                                    orders[entry.key]!.isNotEmpty) ...[
                                  Padding(
                                    padding: const EdgeInsets.only(
                                      top: 8,
                                      bottom: 10,
                                    ),
                                    child: Row(
                                      children: [
                                        Icon(
                                          entry.key.icon,
                                          size: 20,
                                          color: const Color(0xff414437),
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Text(
                                            '${entry.value} · ${orders[entry.key]!.length}',
                                            style: TextStyle(
                                              color: const Color(0xff414437),
                                              fontSize: 18,
                                              fontWeight: FontWeight.w800,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  _ordersList(orders[entry.key]!),
                                ],
                            ],
                          ],
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _StaffCatalogItem {
  final int id;
  final int? categoryId;
  final String category;
  final String name;
  bool isAvailable;

  _StaffCatalogItem({
    required this.id,
    required this.categoryId,
    required this.category,
    required this.name,
    required this.isAvailable,
  });

  factory _StaffCatalogItem.fromJson(Map<String, dynamic> json) {
    int? parseInt(dynamic value) {
      if (value == null) return null;
      if (value is int) return value;
      return int.tryParse(value.toString());
    }

    bool parseBool(dynamic value) {
      if (value is bool) return value;
      if (value is num) return value != 0;

      final normalized = value?.toString().trim().toLowerCase();

      return normalized == 'true' || normalized == '1' || normalized == 'yes';
    }

    return _StaffCatalogItem(
      id: parseInt(json['id']) ?? 0,
      categoryId: parseInt(json['category_id']),
      category: json['category']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      isAvailable: parseBool(json['is_available']),
    );
  }
}

class _PreorderItem {
  final int id;
  final int establishmentId;
  final Map<String, dynamic> details;
  bool get isDelivery => details['fulfillment'] == 'delivery';
  final int? clientId;

  // FLOWRU_PREORDER_STAFF_SPEND_V2
  final int? clientPoints;

  final String clientName;
  final String clientPhone;
  final String orderText;
  final String pickupType;
  final int? pickupMinutes;
  final String status;
  final String paymentMethod;
  final String createdAt;
  final String? pickupAt;
  final double? amountTotal;
  final double? bonusAccrued;

  _PreorderItem({
    this.details = const {},
    required this.id,
    required this.establishmentId,
    required this.clientId,
    required this.clientPoints,
    required this.clientName,
    required this.clientPhone,
    required this.orderText,
    required this.pickupType,
    required this.pickupMinutes,
    required this.status,
    required this.paymentMethod,
    required this.createdAt,
    required this.pickupAt,
    required this.amountTotal,
    required this.bonusAccrued,
  });

  factory _PreorderItem.fromJson(Map<String, dynamic> json) {
    int? parseInt(dynamic v) {
      if (v == null) return null;
      if (v is int) return v;
      return int.tryParse(v.toString());
    }

    double? parseDouble(dynamic v) {
      if (v == null) return null;
      if (v is num) return v.toDouble();
      return double.tryParse(v.toString().replaceAll(',', '.'));
    }

    return _PreorderItem(
      details: json,
      id: parseInt(json['id']) ?? 0,
      establishmentId: parseInt(json['establishment_id']) ?? 0,
      clientId: parseInt(json['client_id']),
      clientPoints: parseInt(json['client_points']),
      clientName: json['client_name']?.toString() ?? '',
      clientPhone: json['client_phone']?.toString() ?? '',
      orderText: json['order_text']?.toString() ?? '',
      pickupType: json['pickup_type']?.toString() ?? 'in_minutes',
      pickupMinutes: parseInt(json['pickup_minutes']),
      status: json['status']?.toString() ?? 'new',
      paymentMethod: json['payment_method']?.toString() ?? 'unknown',
      createdAt: json['created_at']?.toString() ?? '',
      pickupAt: (json['estimated_ready_at'] ?? json['pickup_at'])?.toString(),
      amountTotal: parseDouble(json['amount_total']),
      bonusAccrued: parseDouble(json['bonus_accrued']),
    );
  }

  String _formatTime(String? raw) {
    if (raw == null || raw.trim().isEmpty) return '';

    try {
      final dt = DateTime.parse(raw).toLocal();
      final hh = dt.hour.toString().padLeft(2, '0');
      final mm = dt.minute.toString().padLeft(2, '0');
      return '$hh:$mm';
    } catch (_) {
      return raw;
    }
  }

  String get doneCompactTitle {
    final order = orderText.trim().isEmpty
        ? 'Заказ без описания'
        : orderText.trim();
    final name = clientName.trim();

    if (status == 'expired') {
      if (name.isEmpty) return 'Пропущен: $order';
      return 'Пропущен: $name  $order';
    }

    if (name.isEmpty) return order;

    return 'Заказал: $name  $order';
  }

  String get paymentLabel {
    switch (paymentMethod) {
      case 'card':
        return 'Оплата картой';
      case 'cash':
        return 'Наличными';
      default:
        return 'Оплата не указана';
    }
  }

  IconData get paymentIcon {
    switch (paymentMethod) {
      case 'card':
        return Icons.credit_card_rounded;
      case 'cash':
        return Icons.payments_rounded;
      default:
        return Icons.help_outline_rounded;
    }
  }

  String get createdLabel => _formatTime(createdAt);

  String get pickupLabel {
    final exact = _formatTime(pickupAt);
    if (exact != '') return exact;

    if (pickupType == 'asap') return 'как можно скорее';
    if (pickupType == 'at_time') return 'к выбранному времени';

    final minutes = pickupMinutes ?? 0;
    if (minutes <= 0) return 'как можно скорее';
    return 'через $minutes мин.';
  }
}

class _FutureHandoffScreen extends StatefulWidget {
  final _PreorderItem item;
  final Future<Map<String, dynamic>> Function(Map<String, dynamic>) request;
  const _FutureHandoffScreen({required this.item, required this.request});
  @override
  State<_FutureHandoffScreen> createState() => _FutureHandoffState();
}

class _FutureHandoffState extends State<_FutureHandoffScreen> {
  late final TextEditingController _total;
  Timer? _debounce;
  Map<String, dynamic>? _quote;
  String? _error;
  bool _busy = false;
  int _points = 0;
  int get _base {
    final lines = widget.item.details['items'] as List? ?? [];
    return lines.isNotEmpty
        ? lines.whereType<Map>().fold<int>(
            0,
            (sum, r) =>
                sum + (num.tryParse('${r['total_kopeks']}') ?? 0).round(),
          )
        : ((widget.item.amountTotal ?? 0) * 100).round();
  }

  @override
  void initState() {
    super.initState();
    _total = TextEditingController(text: (_base / 100).toStringAsFixed(2));
    _preview();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _total.dispose();
    super.dispose();
  }

  int? get _gross {
    final text = _total.text.trim().replaceAll(',', '.');
    if (!RegExp(r'^\d+(?:\.\d{1,2})?$').hasMatch(text)) return null;
    final parts = text.split('.');
    return int.parse(parts[0]) * 100 +
        (parts.length == 1 ? 0 : int.parse(parts[1].padRight(2, '0')));
  }

  String _rub(Object? n) => n == null
      ? '—'
      : ((num.tryParse('$n') ?? 0) / 100)
            .toStringAsFixed(2)
            .replaceAll('.00', '');
  Future<void> _preview() async {
    if (_busy) return;
    final total = _gross;
    if (total == null) {
      setState(() {
        _quote = null;
        _error = 'Введите сумму в рублях';
      });
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _quote = null;
    });
    try {
      final q = await widget.request({
        'total_kopeks': total,
        'redeem_points': _points,
      });
      if (mounted) setState(() => _quote = q);
    } catch (e) {
      if (mounted)
        setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _line(String label, Object? value, {bool accent = false}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 10),
    child: Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: TextStyle(
              color: accent ? futureInk : futureSoft,
              fontWeight: accent ? FontWeight.w800 : FontWeight.w500,
              fontSize: 14,
            ),
          ),
        ),
        Text(
          '${_rub(value)} ₽',
          style: TextStyle(
            color: accent ? const Color(0xFF765CE9) : futureInk,
            fontSize: accent ? 24 : 18,
            fontWeight: FontWeight.w800,
          ),
        ),
      ],
    ),
  );
  @override
  Widget build(BuildContext context) {
    final q = _quote;
    final max = (q?['max_points'] as num? ?? 0).toInt();
    return Scaffold(
      backgroundColor: const Color(0xFFF2FAFF),
      body: FutureScene(
        child: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 540),
              child: Column(
                children: [
                  Row(
                    children: [
                      IconButton(
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(Icons.arrow_back_rounded),
                      ),
                      const Expanded(
                        child: Text(
                          'FLOWRU',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: futureInk,
                            letterSpacing: 3,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      const SizedBox(width: 48),
                    ],
                  ),
                  Expanded(
                    child: ListView(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 10,
                      ),
                      children: [
                        FutureHero(
                          title: 'Выдача заказа',
                          subtitle: '№${widget.item.id} · Самовывоз',
                        ),
                        const SizedBox(height: 16),
                        FutureOrbit(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              TextField(
                                controller: _total,
                                enabled: !_busy,
                                textAlign: TextAlign.center,
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                      decimal: true,
                                    ),
                                style: const TextStyle(
                                  color: futureInk,
                                  fontSize: 48,
                                  fontWeight: FontWeight.w900,
                                ),
                                decoration: const InputDecoration(
                                  border: InputBorder.none,
                                  suffixText: '₽',
                                ),
                                onChanged: (_) {
                                  setState(() {
                                    _quote = null;
                                    _points = 0;
                                  });
                                  _debounce?.cancel();
                                  _debounce = Timer(
                                    const Duration(milliseconds: 500),
                                    _preview,
                                  );
                                },
                                onSubmitted: (_) => _preview(),
                              ),
                              const Text(
                                'Итог покупки · можно изменить',
                                style: TextStyle(
                                  color: futureSoft,
                                  fontSize: 13,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),
                        FutureGlass(
                          child: Column(
                            children: [
                              _line('Оплачено онлайн', q?['paid_kopeks']),
                              if ((q?['original_discount_kopeks'] as num? ??
                                      0) >
                                  0)
                                _line(
                                  'Баллы при оформлении',
                                  -(q!['original_discount_kopeks'] as num),
                                ),
                              _line('Добавили в заведении', q?['extra_kopeks']),
                              if ((q?['extra_discount_kopeks'] as num? ?? 0) >
                                  0)
                                _line(
                                  'Баллы на дополнительные покупки',
                                  -(q!['extra_discount_kopeks'] as num),
                                ),
                              const Divider(),
                              _line(
                                'К оплате на кассе',
                                q?['cash_due_kopeks'],
                                accent: true,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),
                        FutureGlass(
                          padding: EdgeInsets.zero,
                          child: ExpansionTile(
                            leading: const Icon(
                              Icons.auto_awesome_outlined,
                              color: futureAqua,
                            ),
                            title: const Text(
                              'Баллы для доплаты',
                              style: TextStyle(
                                color: futureInk,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            subtitle: Text(
                              _points > 0
                                  ? 'Списать $_points баллов'
                                  : 'Доступно ${q?['available'] ?? '—'}',
                              style: const TextStyle(
                                color: futureSoft,
                                fontSize: 12,
                              ),
                            ),
                            children: [
                              Wrap(
                                spacing: 8,
                                children: [
                                  TextButton(
                                    onPressed: _busy || q == null
                                        ? null
                                        : () {
                                            _points = 0;
                                            _preview();
                                          },
                                    child: const Text('Копить'),
                                  ),
                                  TextButton(
                                    onPressed: _busy || q == null || max == 0
                                        ? null
                                        : () {
                                            _points = max;
                                            _preview();
                                          },
                                    child: const Text('Списать максимум'),
                                  ),
                                ],
                              ),
                              if (_points > 0)
                                Slider(
                                  value: _points
                                      .toDouble()
                                      .clamp(0.0, max.toDouble())
                                      .toDouble(),
                                  max: max > 0 ? max.toDouble() : 1,
                                  divisions: max > 0 ? max : null,
                                  label: '$_points',
                                  onChanged: _busy
                                      ? null
                                      : (v) =>
                                            setState(() => _points = v.round()),
                                  onChangeEnd: _busy ? null : (_) => _preview(),
                                ),
                            ],
                          ),
                        ),
                        if (_busy)
                          const Padding(
                            padding: EdgeInsets.all(20),
                            child: Center(
                              child: CircularProgressIndicator(
                                color: futureAqua,
                              ),
                            ),
                          ),
                        if (_error != null)
                          Padding(
                            padding: const EdgeInsets.all(12),
                            child: Text(
                              _error!,
                              style: const TextStyle(color: Colors.redAccent),
                            ),
                          ),
                        TextButton(
                          onPressed: _busy ? null : _preview,
                          child: const Text('Обновить расчёт'),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(18),
                    child: FutureAction(
                      label: (q?['cash_due_kopeks'] as num? ?? 0) > 0
                          ? 'Оплата получена · выдать'
                          : 'Выдать заказ',
                      onTap:
                          _busy ||
                              q == null ||
                              (q['redeem_points'] as num? ?? 0).toInt() !=
                                  _points
                          ? null
                          : () => Navigator.pop(context, {
                              'handoff_total_kopeks': _gross,
                              'handoff_redeem_points': _points,
                              'handoff_cash_received': true,
                              'handoff_confirmed_due_kopeks':
                                  q['cash_due_kopeks'],
                            }),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
