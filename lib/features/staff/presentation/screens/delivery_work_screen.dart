import 'package:flutter/foundation.dart';
import '../../../../flowru_future_ui.dart';
import 'dart:async';
import '../../../auth/data/auth_storage.dart';
import '../../../auth/presentation/screens/login_phone_screen.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../data/delivery_work_api.dart';

const _ink = Color(0xFF0A2B47),
    _mint = Color(0xFF0BAEBB),
    _soft = Color(0xFF557186);

class DeliveryWorkScreen extends StatefulWidget {
  final bool courierLogin;
  final int? establishmentId;
  final String establishmentName;
  const DeliveryWorkScreen({
    super.key,
    this.courierLogin = false,
    this.establishmentId,
    this.establishmentName = '',
  });
  @override
  State<DeliveryWorkScreen> createState() => _DeliveryWorkScreenState();
}

class _DeliveryWorkScreenState extends State<DeliveryWorkScreen>
    with WidgetsBindingObserver {
  final _api = DeliveryWorkApi();
  List<Map<String, dynamic>> _items = [], _couriers = [];
  bool _loading = true, _fetching = false, _busy = false, _history = false;
  int _connected = 0;
  String? _error;
  Timer? _timer;
  bool get _courier => widget.establishmentId == null;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
    _startTimer();
  }

  void _startTimer() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (!_busy) _load(silent: true);
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _startTimer();
      _load(silent: true);
    } else {
      _timer?.cancel();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _load({bool silent = false}) async {
    if (_fetching) return;
    _fetching = true;
    try {
      final data = await _api.request(
        _courier
            ? '/courier/deliveries?offline_v4=true'
            : '/staff/deliveries?establishment_id=${widget.establishmentId}&offline_v4=true',
      );
      if (!mounted) return;
      setState(() {
        _items = (data['items'] as List? ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        _couriers = (data['couriers'] as List? ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        _connected = (data['connected'] as num? ?? 0).toInt();
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (mounted)
        setState(() {
          _loading = false;
          _error = e.toString().replaceFirst('Exception: ', '');
        });
    } finally {
      _fetching = false;
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
      await _load(silent: true);
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))),
        );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _money(dynamic v) =>
      '${((v as num? ?? 0) / 100).toStringAsFixed(2).replaceAll('.00', '')} ₽';
  String _time(dynamic v) {
    final d = DateTime.tryParse('$v')?.toLocal();
    return d == null
        ? ''
        : '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  }

  String _itemText(Map i) {
    final mods = (i['modifiers'] as List? ?? [])
        .whereType<Map>()
        .map((m) => '${m['name'] ?? ''}')
        .where((n) => n.isNotEmpty);
    return '${i['quantity'] ?? 1} × ${i['title'] ?? i['name'] ?? 'Позиция'}${i['variant_name'] == null ? '' : ' · ${i['variant_name']}'}${mods.isEmpty ? '' : ' · ${mods.join(', ')}'}';
  }

  bool _done(Map r) =>
      ['completed', 'cancelled', 'expired'].contains(r['preorder_status']) ||
      ['refunded', 'canceled'].contains(r['state']);
  Future<void> _claim() async {
    final input = TextEditingController();
    final code = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Подключиться как курьер'),
        content: TextField(
          controller: input,
          autocorrect: false,
          enableSuggestions: false,
          decoration: const InputDecoration(
            labelText: 'Код от владельца',
            helperText: 'Получите код в заведении',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Назад'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, input.text.trim()),
            child: const Text('Подключить'),
          ),
        ],
      ),
    );
    input.dispose();
    if (code == null || code.isEmpty) return;
    await _run(() async {
      await _api.request('/courier/deliveries/claim', data: {'code': code});
    });
  }

  Future<void> _assign(Map r) async {
    final available = _couriers.where((c) => c['connected'] == true).toList();
    if (available.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Владелец должен подключить курьера в админке'),
        ),
      );
      return;
    }
    final id = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(ctx).size.height * 0.65,
          ),
          child: ListView(
            shrinkWrap: true,
            children: [
              const Padding(
                padding: EdgeInsets.all(18),
                child: Text(
                  'Кому передать заказ',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
                ),
              ),
              ...available.map(
                (c) => ListTile(
                  leading: const Icon(Icons.delivery_dining_rounded),
                  title: Text('${c['name']}'),
                  onTap: () => Navigator.pop(ctx, (c['id'] as num).toInt()),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (id != null)
      await _run(() async {
        await _api.request(
          r['offline_delivery'] == true
              ? '/staff/offline-deliveries/${r['id']}/assign'
              : '/staff/deliveries/${r['id']}/assign',
          data: {'courier_id': id},
        );
      });
  }

  Future<void> _status(Map r, String status) async {
    int? minutes;
    String? comment;
    if (status == 'in_work') {
      final input = TextEditingController();
      final result = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Когда будет готово?'),
          content: TextField(
            controller: input,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: 'Минут на приготовление',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Назад'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, input.text.trim()),
              child: const Text('Принять'),
            ),
          ],
        ),
      );
      input.dispose();
      if (result == null) return;
      minutes = int.tryParse(result);
      if (minutes == null || minutes < 1 || minutes > 180) {
        if (mounted)
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Укажите от 1 до 180 минут')),
          );
        return;
      }
    }
    if (status == 'cancelled') {
      final input = TextEditingController();
      final result = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Отменить доставку?'),
          content: TextField(
            controller: input,
            maxLength: 300,
            decoration: const InputDecoration(
              labelText: 'Причина отмены',
              helperText: 'После отмены запросим возврат оплаты',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Назад'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, input.text.trim()),
              child: const Text('Отменить заказ'),
            ),
          ],
        ),
      );
      input.dispose();
      if (result == null) return;
      if (result.isEmpty) return;
      comment = result;
    }
    await _run(() async {
      await _api.request(
        '/staff/preorders/${r['preorder_id']}/status',
        data: {
          'status': status,
          if (minutes != null) 'prepare_minutes': minutes,
          if (comment != null) 'staff_comment': comment,
        },
      );
    });
  }

  Future<void> _offlineStep(Map r, String action) async {
    final s = r['offline_settlement'];
    if (s is! Map ||
        s['amount_kopeks'] is! int ||
        !['cash', 'terminal'].contains(s['method']))
      return;
    final amount = s['amount_kopeks'] as int;
    String reference = '';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          action == 'pickup'
              ? 'Заказ у вас?'
              : 'Подтверждение оплаты и передачи',
        ),
        content: action == 'pickup'
            ? const Text('Подтвердите получение заказа.')
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Получено: ${_v4Money(amount)}. Подтверждайте только после фактической оплаты и передачи заказа.',
                  ),
                  if (amount > 0)
                    TextField(
                      maxLength: 200,
                      decoration: const InputDecoration(
                        labelText: 'Номер чека',
                      ),
                      onChanged: (v) => reference = v.trim(),
                    ),
                ],
              ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Отмена'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Подтвердить'),
          ),
        ],
      ),
    );
    if (!mounted || ok != true) return;
    if (action != 'pickup' && amount > 0 && reference.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Укажите номер чека')));
      return;
    }
    await _run(() async {
      await _api.request(
        '/courier/offline-deliveries/${r['id']}/${action == 'pickup' ? 'pickup' : 'complete'}',
        data: action == 'pickup'
            ? <String, dynamic>{}
            : {'amount_kopeks': amount, 'receipt_reference': reference},
      );
    });
  }

  String _v4Money(dynamic value) =>
      value is num ? '${(value / 100).toStringAsFixed(2)} ₽' : '—';

  Widget _v4Settlement(Map r) {
    final s = r['offline_settlement'];
    if (s is! Map) return const SizedBox.shrink();
    return FutureGlass(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            s['method'] == 'terminal'
                ? 'Оплата терминалом'
                : 'Оплата наличными',
            style: const TextStyle(
              fontWeight: FontWeight.w800,
              color: futureInk,
            ),
          ),
          Text(
            s['collected'] == true
                ? 'Оплата подтверждена'
                : 'К получению: ${_v4Money(s['amount_kopeks'])}',
          ),
          if (s['method'] == 'cash' && s['tendered_kopeks'] != null)
            Text(
              'Купюра: ${_v4Money(s['tendered_kopeks'])} · Сдача: ${_v4Money(s['change_kopeks'])}',
            ),
        ],
      ),
    );
  }

  Future<void> _step(Map r, String action) async {
    if (r['offline_delivery'] == true) {
      await _offlineStep(r, action);
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          action == 'pickup' ? 'Заказ у вас?' : 'Заказ передан клиенту?',
        ),
        content: Text(
          action == 'pickup'
              ? 'Подтвердите получение заказа в заведении.'
              : 'После подтверждения доставка будет завершена.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Назад'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Подтвердить'),
          ),
        ],
      ),
    );
    if (ok == true)
      await _run(() async {
        await _api.request(
          '/courier/deliveries/${r['id']}/step',
          data: {'action': action},
        );
      });
  }

  Widget _button(String text, VoidCallback tap, {bool secondary = false}) =>
      secondary
      ? TextButton(onPressed: _busy ? null : tap, child: Text(text))
      : FilledButton(
          onPressed: _busy ? null : tap,
          style: FilledButton.styleFrom(backgroundColor: _mint),
          child: Text(text),
        );
  Future<void> _route(Map place) async {
    final address = (place['address'] ?? '').toString();
    final lat = num.tryParse('${place['latitude']}'),
        lon = num.tryParse('${place['longitude']}');
    if ((lat == null || lon == null) && address.isEmpty) return;
    if (!kIsWeb && lat != null && lon != null) {
      final native = Uri.parse(
        'dgis://2gis.ru/routeSearch/rsType/pedestrian/to/$lon,$lat',
      );
      if (await canLaunchUrl(native) &&
          await launchUrl(native, mode: LaunchMode.externalApplication))
        return;
    }
    final query = lat != null && lon != null ? '$lat,$lon' : address;
    await launchUrl(
      Uri.https('2gis.ru', '/search/$query'),
      mode: LaunchMode.externalApplication,
    );
  }

  Widget _order(Map<String, dynamic> r) {
    final done = _done(r),
        phase = '${r['delivery_phase']}',
        status = '${r['preorder_status']}';
    final cancelled =
        status == 'cancelled' ||
        status == 'expired' ||
        ['refunded', 'canceled'].contains(r['state']) ||
        r['desired_action'] == 'cancel';
    final pickup = r['pickup_location'] is Map
        ? Map<String, dynamic>.from(r['pickup_location'] as Map)
        : <String, dynamic>{};
    final address = r['delivery_address'] is Map
        ? Map<String, dynamic>.from(r['delivery_address'] as Map)
        : <String, dynamic>{};
    final onWay = phase == 'on_way';
    final place = onWay ? address : pickup;
    final ready = DateTime.tryParse(
      '${onWay ? r['estimated_delivery_to'] : r['estimated_ready_at']}',
    );
    final minutes = ready == null
        ? null
        : (ready.difference(DateTime.now()).inSeconds / 60).ceil();
    final headline = cancelled
        ? 'Отменён'
        : done
        ? 'Доставлен'
        : status == 'ready' && !onWay
        ? 'Можно забирать'
        : minutes == null
        ? 'Уточняем время'
        : minutes > 0
        ? 'Через $minutes мин'
        : onWay
        ? 'Доставьте заказ'
        : 'Подойдите к заведению';
    final next = onWay
        ? 'Доставить заказ №${r['preorder_id']}'
        : 'Забрать заказ №${r['preorder_id']}';
    final items = (r['items'] as List? ?? []).whereType<Map>().toList();
    final routeReady =
        (place['address'] ?? '').toString().isNotEmpty ||
        (place['latitude'] != null && place['longitude'] != null);
    return Padding(
      padding: const EdgeInsets.only(bottom: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FutureHero(
            imageAsset: 'assets/flowru_future/courier.png',
            title: headline,
            subtitle: next,
            height: 185,
          ),
          const SizedBox(height: 12),
          FutureGlass(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      onWay ? Icons.home_outlined : Icons.local_cafe_outlined,
                      color: futureAqua,
                      size: 28,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            onWay
                                ? '${r['client_name'] ?? 'Клиент'}'
                                : '${pickup['name'] ?? 'Заведение'}',
                            style: const TextStyle(
                              color: futureInk,
                              fontSize: 19,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 5),
                          Text(
                            (place['address'] ?? '').toString().isEmpty
                                ? 'Адрес заведения не указан'
                                : '${place['address']}',
                            style: const TextStyle(
                              color: futureSoft,
                              fontSize: 13,
                              height: 1.4,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                FutureAction(
                  label: onWay ? 'Маршрут к клиенту' : 'Маршрут до заведения',
                  onTap: routeReady ? () => _route(place) : null,
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          FutureGlass(
            child: Row(
              children: [
                for (final label in ['Готовится', 'Можно забрать', 'В пути'])
                  Expanded(
                    child: Column(
                      children: [
                        Icon(
                          label == 'Готовится'
                              ? Icons.local_cafe_outlined
                              : label == 'Можно забрать'
                              ? Icons.shopping_bag_outlined
                              : Icons.delivery_dining_rounded,
                          color:
                              (onWay
                                  ? label == 'В пути'
                                  : status == 'ready'
                                  ? label == 'Можно забрать'
                                  : label == 'Готовится')
                              ? futureAqua
                              : futureSoft,
                          size: 23,
                        ),
                        const SizedBox(height: 7),
                        Text(
                          label,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color:
                                (onWay
                                    ? label == 'В пути'
                                    : status == 'ready'
                                    ? label == 'Можно забрать'
                                    : label == 'Готовится')
                                ? futureInk
                                : futureSoft,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          FutureGlass(
            padding: EdgeInsets.zero,
            child: ExpansionTile(
              leading: const Icon(
                Icons.person_outline_rounded,
                color: futureInk,
              ),
              title: Text(
                onWay ? 'Адрес и связь' : 'Кому доставить',
                style: const TextStyle(
                  color: futureInk,
                  fontWeight: FontWeight.w800,
                  fontSize: 14,
                ),
              ),
              subtitle: Text(
                '${r['client_name'] ?? 'Клиент'} · ${address['address'] ?? 'Адрес уточняется'}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: futureSoft, fontSize: 12),
              ),
              childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
              children: [
                Text(
                  'Квартира ${r['apartment'] ?? '—'} · подъезд ${r['entrance'] ?? '—'} · этаж ${r['floor'] ?? '—'}',
                  style: const TextStyle(color: futureInk, fontSize: 13),
                ),
                if ('${r['delivery_note'] ?? ''}'.isNotEmpty)
                  Text(
                    '${r['delivery_note']}',
                    style: const TextStyle(color: futureSoft, fontSize: 13),
                  ),
                if ('${r['client_phone'] ?? ''}'.isNotEmpty)
                  TextButton.icon(
                    onPressed: () => launchUrl(
                      Uri(scheme: 'tel', path: '${r['client_phone']}'),
                    ),
                    icon: const Icon(Icons.phone_outlined),
                    label: const Text('Связаться с клиентом'),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          FutureGlass(
            child: Row(
              children: [
                const Icon(Icons.schedule_rounded, color: futureSoft),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Доставка  ${_time(r['estimated_delivery_from'])}–${_time(r['estimated_delivery_to'])}',
                    style: const TextStyle(
                      color: futureInk,
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          FutureGlass(
            padding: EdgeInsets.zero,
            child: ExpansionTile(
              leading: const Icon(
                Icons.shopping_bag_outlined,
                color: futureInk,
              ),
              title: Text(
                'Состав · ${flowruPositionCount(items.length)}',
                style: const TextStyle(
                  color: futureInk,
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
              subtitle: Text(
                '${r['amount'] ?? '—'} ₽ · ${r['courier_name'] ?? ''}',
                style: const TextStyle(color: futureSoft, fontSize: 12),
              ),
              childrenPadding: const EdgeInsets.all(16),
              children: [
                for (final item in items)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        '${item['quantity']} × ${item['name'] ?? ''}${item['variant_name'] == null ? '' : ' · ${item['variant_name']}'}',
                        style: const TextStyle(color: futureInk, fontSize: 13),
                      ),
                    ),
                  ),
                if ('${r['order_text'] ?? ''}'.isNotEmpty)
                  Text(
                    '${r['order_text']}',
                    style: const TextStyle(color: futureSoft, fontSize: 12),
                  ),
              ],
            ),
          ),
          if (r['offline_delivery'] == true) ...[
            const SizedBox(height: 12),
            _v4Settlement(r),
          ],
          if (!done && !cancelled) ...[
            const SizedBox(height: 14),
            if (_courier)
              FutureAction(
                label: onWay
                    ? 'Передал клиенту'
                    : status == 'ready'
                    ? 'Забрал заказ'
                    : 'Ждём готовности',
                onTap: _busy
                    ? null
                    : onWay
                    ? () => _step(r, 'delivered')
                    : phase == 'assigned' && status == 'ready'
                    ? () => _step(r, 'pickup')
                    : null,
              )
            else
              Wrap(
                spacing: 8,
                children: [
                  _button(
                    'Назначить курьера',
                    () => _assign(r),
                    secondary: true,
                  ),
                  if (status == 'in_work')
                    _button('Заказ готов', () => _status(r, 'ready')),
                ],
              ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final visible = _items.where((r) => _done(r) == _history).toList();
    if (!_history)
      visible.sort((a, b) {
        int rank(Map r) => r['delivery_phase'] == 'on_way'
            ? 0
            : r['preorder_status'] == 'ready'
            ? 1
            : 2;
        final result = rank(a).compareTo(rank(b));
        if (result != 0) return result;
        return '${a['estimated_delivery_to'] ?? a['created_at']}'.compareTo(
          '${b['estimated_delivery_to'] ?? b['created_at']}',
        );
      });
    return Scaffold(
      backgroundColor: const Color(0xFFF2FAFF),
      appBar: AppBar(
        backgroundColor: const Color(0xFFF2FAFF),
        foregroundColor: _ink,
        title: Text(
          _courier ? 'Сейчас' : 'Доставка',
          style: const TextStyle(fontWeight: FontWeight.w900, color: futureInk),
        ),
        actions: [
          if (widget.establishmentId == 2)
            IconButton(
              tooltip: 'Выдача напитков',
              icon: const Icon(Icons.local_cafe),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => _StaffDrinkPage(
                    api: _api,
                    establishmentId: widget.establishmentId!,
                  ),
                ),
              ),
            ),
          if (_courier && !widget.courierLogin)
            IconButton(
              onPressed: _busy ? null : _claim,
              tooltip: 'Код подключения',
              icon: const Icon(Icons.add_link_rounded),
            ),
          IconButton(
            onPressed: () => _load(),
            icon: const Icon(Icons.refresh_rounded),
          ),
          if (widget.courierLogin)
            IconButton(
              tooltip: 'Мои финансы',
              icon: const Icon(Icons.account_balance_wallet_outlined),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => _CourierPayrollPage(api: _api),
                ),
              ),
            ),
          if (widget.courierLogin)
            IconButton(
              tooltip: 'Выйти',
              onPressed: () async {
                await AuthStorage.clearSessionButKeepBiometric();
                if (mounted)
                  Navigator.of(context).pushAndRemoveUntil(
                    MaterialPageRoute(builder: (_) => const LoginPhoneScreen()),
                    (_) => false,
                  );
              },
              icon: const Icon(Icons.logout_rounded),
            ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: Column(
            children: [
              if (widget.establishmentName.isNotEmpty)
                Text(
                  widget.establishmentName,
                  style: const TextStyle(color: _soft),
                ),
              Padding(
                padding: const EdgeInsets.all(14),
                child: Row(
                  children: [
                    Expanded(
                      child: TextButton(
                        onPressed: () => setState(() => _history = false),
                        child: Text(
                          'Активные · ${_items.where((r) => !_done(r)).length}',
                          style: TextStyle(
                            fontWeight: !_history
                                ? FontWeight.w800
                                : FontWeight.w500,
                            color: _ink,
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      child: TextButton(
                        onPressed: () => setState(() => _history = true),
                        child: Text(
                          'История',
                          style: TextStyle(
                            fontWeight: _history
                                ? FontWeight.w800
                                : FontWeight.w500,
                            color: _ink,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (_busy) const LinearProgressIndicator(color: _mint),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(
                    _error!,
                    style: const TextStyle(color: Colors.redAccent),
                  ),
                ),
              Expanded(
                child: _loading
                    ? const Center(
                        child: CircularProgressIndicator(color: _mint),
                      )
                    : RefreshIndicator(
                        onRefresh: () => _load(),
                        child: ListView(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 28),
                          physics: const AlwaysScrollableScrollPhysics(),
                          children: [
                            if (_courier &&
                                !widget.courierLogin &&
                                _connected == 0)
                              Padding(
                                padding: const EdgeInsets.all(20),
                                child: Column(
                                  children: [
                                    const Icon(
                                      Icons.delivery_dining_rounded,
                                      size: 64,
                                      color: _mint,
                                    ),
                                    const SizedBox(height: 16),
                                    const Text(
                                      'Подключитесь к заведению',
                                      style: TextStyle(
                                        fontSize: 20,
                                        fontWeight: FontWeight.w800,
                                        color: _ink,
                                      ),
                                    ),
                                    const SizedBox(height: 8),
                                    const Text(
                                      'Владелец выдаст код. После подключения здесь появятся назначенные вам доставки.',
                                      textAlign: TextAlign.center,
                                      style: TextStyle(color: _soft),
                                    ),
                                    const SizedBox(height: 16),
                                    _button('Ввести код', _claim),
                                  ],
                                ),
                              ),
                            if (visible.isEmpty &&
                                (!_courier || _connected > 0))
                              const Padding(
                                padding: EdgeInsets.all(28),
                                child: Text(
                                  'Здесь пока нет заказов',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(color: _soft),
                                ),
                              ),
                            ...visible.map(_order),
                          ],
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// V5.6: courier-only payroll screen; all amounts are server-authoritative.

// V5.6: courier-only payroll screen; all amounts are server-authoritative.
class _CourierPayrollPage extends StatefulWidget {
  const _CourierPayrollPage({required this.api});
  final DeliveryWorkApi api;
  @override
  State<_CourierPayrollPage> createState() => _CourierPayrollPageState();
}

class _CourierPayrollPageState extends State<_CourierPayrollPage> {
  Map? _data;
  bool _busy = false;
  String? _error;
  @override
  void initState() {
    super.initState();
    _load();
  }

  String _rub(dynamic v) =>
      v is num ? '${(v / 100).toStringAsFixed(2)} ₽' : '—';
  String _date(dynamic v) {
    final d = DateTime.tryParse('$v')?.toLocal();
    if (d == null) return '—';
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(d.day)}.${two(d.month)}.${d.year} ${two(d.hour)}:${two(d.minute)}';
  }

  List<Map> _rows(String key) => (_data?[key] is List)
      ? (_data![key] as List).whereType<Map>().toList()
      : <Map>[];
  List<Map> _cashHistory() {
    final cash = _data?['cash'];
    final history = cash is Map ? cash['history'] : null;
    return history is List ? history.whereType<Map>().toList() : <Map>[];
  }

  Future<void> _load({String? action, int? shiftId}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (action != null) {
        await widget.api.request(
          '/courier/payroll/$action',
          data: action == 'start'
              ? <String, dynamic>{}
              : <String, dynamic>{'shift_id': shiftId},
        );
      }
      final result = await widget.api.request('/courier/payroll');
      if (mounted) setState(() => _data = result);
    } catch (_) {
      if (mounted)
        setState(
          () => _error =
              'Не удалось обновить финансы. Обновите данные перед повторной операцией.',
        );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _end(int id) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Завершить смену?'),
        content: const Text(
          'Убедитесь, что все доставки завершены. Начисления рассчитываются сервером.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Отмена'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Завершить'),
          ),
        ],
      ),
    );
    if (mounted && ok == true) await _load(action: 'end', shiftId: id);
  }

  @override
  Widget build(BuildContext context) {
    final rate = _data?['rate'];
    final balance = _data?['balance'];
    final shifts = _rows('shifts');
    final open = shifts.where((s) => s['ended_at'] == null).toList();
    final current = open.isEmpty ? null : open.first;
    final enabled = rate is Map && rate['enabled'] == true;
    final canAct = !_busy && _error == null && _data != null;
    return Scaffold(
      backgroundColor: const Color(0xFFF2FAFF),
      appBar: AppBar(
        title: const Text('Мои финансы'),
        actions: [
          IconButton(
            tooltip: 'Мотивация',
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => _CourierMotivationPage(api: widget.api),
              ),
            ),
            icon: const Icon(Icons.emoji_events),
          ),
          IconButton(
            onPressed: _busy ? null : () => _load(),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () => _load(),
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(16),
          children: [
            if (_busy) const LinearProgressIndicator(),
            if (_error != null)
              Text(_error!, style: const TextStyle(color: Colors.red)),
            if (_data != null) ...[
              FutureGlass(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('К выплате'),
                    Text(
                      _rub(balance is Map ? balance['balance_kopeks'] : null),
                      style: const TextStyle(
                        fontSize: 32,
                        fontWeight: FontWeight.w900,
                        color: futureInk,
                      ),
                    ),
                    Text(
                      'Начислено: ${_rub(balance is Map ? balance['earned_kopeks'] : null)}',
                    ),
                    Text(
                      'Выплачено: ${_rub(balance is Map ? balance['paid_kopeks'] : null)}',
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              FutureGlass(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      current == null
                          ? 'Смена не открыта'
                          : 'Смена открыта с ${_date(current['started_at'])}',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    if (!enabled)
                      const Text('Финансовый модуль пока не активирован'),
                    Text(
                      'За смену: ${_rub(current != null
                          ? current['shift_kopeks']
                          : rate is Map
                          ? rate['shift_kopeks']
                          : null)}',
                    ),
                    Text(
                      'За доставку: ${_rub(current != null
                          ? current['delivery_kopeks']
                          : rate is Map
                          ? rate['delivery_kopeks']
                          : null)}',
                    ),
                    const SizedBox(height: 12),
                    if (current == null)
                      FilledButton(
                        onPressed: canAct && enabled
                            ? () => _load(action: 'start')
                            : null,
                        child: const Text('Начать смену'),
                      )
                    else
                      FilledButton(
                        onPressed: canAct && current['id'] is int
                            ? () => _end(current['id'] as int)
                            : null,
                        child: const Text('Завершить смену'),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              FutureGlass(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Статистика заработка',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    if (_rows('periods').isEmpty)
                      const Text('Статистика недоступна'),
                    for (final period in _rows('periods'))
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text('Последние ${period['days']} дн.'),
                        subtitle: Text(
                          'Смены: ${period['shifts']} · Доставки: ${period['deliveries']}',
                        ),
                        trailing: Text(_rub(period['earned_kopeks'])),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              FutureGlass(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Наличные клиентов',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    if (_data?['cash'] is Map) ...[
                      const Text('Осталось сдать'),
                      Text(
                        _rub(_data!['cash']['outstanding']),
                        style: const TextStyle(
                          fontSize: 28,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Text('Получено: ${_rub(_data!['cash']['received'])}'),
                      Text('Сдано: ${_rub(_data!['cash']['returned'])}'),
                      const Divider(),
                      const Text('История сдачи наличных'),
                      if (_cashHistory().isEmpty)
                        const Text('Операций пока нет'),
                      for (final entry in _cashHistory())
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(_rub(entry['amount_kopeks'])),
                          subtitle: Text(
                            '${_date(entry['created_at'])} · ${entry['reference'] ?? ''}',
                          ),
                        ),
                    ] else
                      const Text('Данные о наличных недоступны'),
                    const Text(
                      'Наличные клиентов не входят в заработную плату.',
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              const Text(
                'Начисления',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
              ),
              if (_rows('accruals').isEmpty) const Text('Начислений пока нет'),
              for (final a in _rows('accruals'))
                ListTile(
                  title: Text(
                    a['kind'] == 'shift'
                        ? 'Рабочая смена'
                        : a['kind'] == 'delivery'
                        ? 'Доставка'
                        : 'Начисление',
                  ),
                  subtitle: Text(_date(a['created_at'])),
                  trailing: Text(_rub(a['amount_kopeks'])),
                ),
              const Text(
                'Выплаты',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
              ),
              if (_rows('payouts').isEmpty) const Text('Выплат пока нет'),
              for (final a in _rows('payouts'))
                ListTile(
                  title: Text(_rub(a['amount_kopeks'])),
                  subtitle: Text(_date(a['created_at'])),
                ),
              const Text(
                'История смен',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
              ),
              for (final s in shifts)
                ListTile(
                  title: Text(_date(s['started_at'])),
                  subtitle: Text(
                    s['ended_at'] == null
                        ? 'Открыта'
                        : 'Завершена: ${_date(s['ended_at'])}',
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class _CourierMotivationPage extends StatefulWidget {
  const _CourierMotivationPage({required this.api});
  final DeliveryWorkApi api;
  @override
  State<_CourierMotivationPage> createState() => _CourierMotivationPageState();
}

class _CourierMotivationPageState extends State<_CourierMotivationPage> {
  Map? data;
  bool busy = false;
  bool failed = false;
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    if (busy) return;
    setState(() {
      busy = true;
      failed = false;
    });
    try {
      final result = await widget.api.request('/courier/motivation');
      if (mounted) setState(() => data = result);
    } catch (_) {
      if (mounted)
        setState(() {
          failed = true;
          data = null;
        });
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  String money(dynamic value) =>
      value is num ? '${(value / 100).toStringAsFixed(2)} ₽' : '—';
  Widget tile(IconData icon, String label, String value, String detail) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: FutureGlass(
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(icon, color: const Color(0xFF0BAEBB)),
            title: Text(label),
            subtitle: Text(detail),
            trailing: Text(
              value,
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
            ),
          ),
        ),
      );
  @override
  Widget build(BuildContext context) {
    final current = data?['current_shift'];
    final config = data?['config'];
    final enabled = data?['enabled'] == true;
    final history = data?['history'];
    final shift = current is Map ? current : <String, dynamic>{};
    final goal = shift['goal'] is num ? shift['goal'] as num : 0;
    final count = shift['deliveries'] is num ? shift['deliveries'] as num : 0;
    final rate = config is Map ? config['cashback_bps'] : null;
    return Scaffold(
      backgroundColor: const Color(0xFFF2FAFF),
      appBar: AppBar(
        title: const Text('Моя мотивация'),
        actions: [
          IconButton(
            onPressed: busy ? null : load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(16),
          children: [
            if (busy) const LinearProgressIndicator(),
            if (failed)
              const Text(
                'Не удалось загрузить мотивацию. Потяните экран вниз для повтора.',
              ),
            if (data != null && !enabled)
              FutureGlass(
                child: const Text('Программа мотивации пока не активирована.'),
              ),
            if (enabled) ...[
              FutureGlass(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Цель на смену',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 12),
                    if (current == null)
                      const Text('Начните рабочую смену в разделе финансов.')
                    else ...[
                      Text(
                        goal > 0
                            ? '$count / $goal доставок'
                            : '$count доставок',
                        style: const TextStyle(
                          fontSize: 28,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      if (goal > 0)
                        LinearProgressIndicator(
                          value: (count / goal).clamp(0.0, 1.0).toDouble(),
                        ),
                      if (shift['goal_reached'] == true)
                        const Text('Цель достигнута!'),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 12),
              tile(
                Icons.local_cafe,
                'Бесплатные напитки',
                '${shift['drinks_remaining'] ?? 0}',
                'Выдачу подтверждает сотрудник заведения',
              ),
              tile(
                Icons.percent,
                'Персональный кешбэк',
                rate is num ? '${rate / 100}%' : '—',
                'Настроенная ставка; условия начисления зависят от канала покупки',
              ),
              tile(
                Icons.emoji_events,
                'Расчётная премия',
                money(shift['tier_kopeks']),
                'Предварительный расчёт, не выплата',
              ),
              const SizedBox(height: 8),
              const Text(
                'История смен',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
              ),
              if (history is List)
                for (final item in history.whereType<Map>())
                  ListTile(
                    title: Text('Смена №${item['shift_id']}'),
                    subtitle: Text('Доставок: ${item['deliveries']}'),
                    trailing: Text(
                      item['shift_closed'] == true ? 'Завершена' : 'Открыта',
                    ),
                  ),
            ],
          ],
        ),
      ),
    );
  }
}

class _StaffDrinkPage extends StatefulWidget {
  const _StaffDrinkPage({required this.api, required this.establishmentId});
  final DeliveryWorkApi api;
  final int establishmentId;
  @override
  State<_StaffDrinkPage> createState() => _StaffDrinkPageState();
}

class _StaffDrinkPageState extends State<_StaffDrinkPage> {
  Map? data;
  bool busy = false;
  bool uncertain = false;
  Map? pending;
  String message = '';
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    if (busy || uncertain) return;
    setState(() {
      busy = true;
      message = '';
    });
    try {
      final r = await widget.api.request(
        '/staff/motivation/shifts?establishment_id=${widget.establishmentId}',
      );
      if (mounted) setState(() => data = r);
    } catch (_) {
      if (mounted)
        setState(() {
          data = null;
          message = 'Не удалось загрузить смены';
        });
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> issue(Map row) async {
    if (busy) return;
    if (!uncertain) {
      final yes = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Подтвердить выдачу напитка?'),
          content: Text('${row['name']}'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Отмена'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Выдан'),
            ),
          ],
        ),
      );
      if (!mounted || yes != true || busy) return;
      pending = row;
    }
    final p = pending!;
    setState(() {
      busy = true;
      message = '';
    });
    try {
      await widget.api.request(
        '/staff/motivation/drink',
        data: {'shift_id': p['shift_id'], 'operation_id': p['operation_id']},
      );
      if (!mounted) return;
      setState(() {
        uncertain = false;
        pending = null;
        data = null;
        busy = false;
      });
      await load();
    } catch (_) {
      if (mounted)
        setState(() {
          uncertain = true;
          message =
              'Выдача не подтверждена. Повторите ту же операцию, не выдавая второй напиток.';
        });
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final rows = data?['shifts'];
    return Scaffold(
      appBar: AppBar(
        title: const Text('Бесплатные напитки'),
        actions: [
          IconButton(
            onPressed: busy || uncertain ? null : load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (busy) const LinearProgressIndicator(),
          if (message.isNotEmpty) Text(message),
          if (uncertain && pending != null)
            FilledButton(
              onPressed: busy ? null : () => issue(pending!),
              child: const Text('Повторить подтверждение'),
            ),
          if (data?['enabled'] == false)
            const Text('Мотивация пока не активирована'),
          if (data?['enabled'] == true && rows is List && rows.isEmpty)
            const Text('Нет открытых смен'),
          if (rows is List)
            for (final row in rows.whereType<Map>())
              FutureGlass(
                child: ListTile(
                  leading: const Icon(Icons.local_cafe),
                  title: Text('${row['name']}'),
                  subtitle: Text('Доступно: ${row['drinks_remaining']}'),
                  trailing: FilledButton(
                    onPressed:
                        busy ||
                            uncertain ||
                            (row['drinks_remaining'] is! num) ||
                            row['drinks_remaining'] <= 0
                        ? null
                        : () => issue(row),
                    child: const Text('Выдать'),
                  ),
                ),
              ),
        ],
      ),
    );
  }
}

String flowruPositionCount(int n) {
  final a = n % 100;
  final b = n % 10;
  return '$n ${a >= 11 && a <= 14
      ? 'позиций'
      : b == 1
      ? 'позиция'
      : b >= 2 && b <= 4
      ? 'позиции'
      : 'позиций'}';
}
