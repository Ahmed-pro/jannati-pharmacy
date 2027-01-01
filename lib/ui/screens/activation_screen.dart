import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../../license/license.dart';
import '../../license/license_service.dart';
import '../widgets/brand.dart';
import '../widgets/common.dart';

/// رقم الجهاز وخانة كود التفعيل. تظهر قبل أي شيء في تثبيت جديد، ومن
/// الإعدادات والتنبيه لصيدلية تعمل.
class ActivationScreen extends StatefulWidget {
  const ActivationScreen({super.key, required this.service});
  final LicenseService service;

  @override
  State<ActivationScreen> createState() => _ActivationScreenState();
}

class _ActivationScreenState extends State<ActivationScreen> {
  final _code = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _paste() async {
    final d = await Clipboard.getData(Clipboard.kTextPlain);
    if (d?.text != null && mounted) setState(() => _code.text = d!.text!);
  }

  Future<void> _activate() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final l = await widget.service.activate(_code.text);
      if (!mounted) return;
      showSuccess(context, 'تم التفعيل: ${l.name}');
      if (Navigator.of(context).canPop()) Navigator.of(context).pop();
    } on LicenseException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.service;
    final t = Theme.of(context);
    return Scaffold(
      appBar: Navigator.of(context).canPop()
          ? AppBar(title: const Text('تفعيل التطبيق'))
          : null,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const BrandHeader(size: 120),
                  const SizedBox(height: 16),
                  Text(
                    licenseStatusText(s),
                    textAlign: TextAlign.center,
                    style: t.textTheme.titleMedium,
                  ),
                  const SizedBox(height: 16),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        children: [
                          const Text('رقم هذا الجهاز'),
                          SelectableText(
                            s.deviceCode,
                            textDirection: TextDirection.ltr,
                            textAlign: TextAlign.right,
                            style: t.textTheme.headlineSmall?.copyWith(
                              fontWeight: FontWeight.bold,
                              letterSpacing: 2,
                            ),
                          ),
                          const SizedBox(height: 8),
                          OutlinedButton.icon(
                            onPressed: () => SharePlus.instance.share(
                              ShareParams(
                                text:
                                    'طلب تفعيل $brandName\n'
                                    'رقم الجهاز: ${s.deviceCode}',
                              ),
                            ),
                            icon: const Icon(Icons.share_outlined),
                            label: const Text('إرسال الرقم للمطوّر'),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: _code,
                    minLines: 2,
                    maxLines: 5,
                    textDirection: TextDirection.ltr,
                    textAlign: TextAlign.right,
                    decoration: InputDecoration(
                      labelText: 'كود التفعيل',
                      errorText: _error,
                      errorMaxLines: 3,
                      suffixIcon: IconButton(
                        tooltip: 'لصق',
                        icon: const Icon(Icons.content_paste),
                        onPressed: _paste,
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    onPressed: _busy ? null : _activate,
                    icon: const Icon(Icons.lock_open),
                    label: const Text('تفعيل'),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'التفعيل والعمل لا يحتاجان إنترنت.',
                    textAlign: TextAlign.center,
                    style: t.textTheme.bodySmall,
                  ),
                  const DeveloperCredit(),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

String licenseStatusText(LicenseService s) => switch (s.state) {
  LicenseState.none => 'أدخل كود التفعيل الخاص بصيدليتك',
  LicenseState.grace => 'باقي ${s.daysLeft} يوم لإدخال كود التفعيل',
  LicenseState.active =>
    s.license!.expiry == null
        ? 'مفعّل لـ ${s.license!.name}'
        : 'مفعّل لـ ${s.license!.name} حتى ${s.license!.expiry}',
  LicenseState.readOnly =>
    s.revoked
        ? 'الجهاز موقوف من المطوّر. بياناتك محفوظة وتقدر تشوفها'
        : 'انتهى التفعيل. بياناتك محفوظة وتقدر تشوفها، '
              'وللبيع والتسجيل أدخل كودًا جديدًا',
};

/// شريط تنبيه أعلى التطبيق عند المهلة أو قرب الانتهاء أو بعده.
class LicenseBanner extends StatelessWidget {
  const LicenseBanner({super.key, required this.service, this.demo = false});
  final LicenseService service;

  /// نسخة العرض: الأيام الباقية فقط، بلا كود تفعيل.
  final bool demo;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: service,
    builder: (context, _) {
      final left = service.daysLeft;
      final soon =
          service.state == LicenseState.active &&
          left != null &&
          left <= LicenseService.warnDays;
      if (service.state == LicenseState.active && !soon) {
        return const SizedBox.shrink();
      }
      final c = Theme.of(context).colorScheme;
      final stop = service.isReadOnly;
      return Material(
        color: stop ? c.errorContainer : c.secondaryContainer,
        child: ListTile(
          dense: true,
          leading: Icon(stop ? Icons.lock_outline : Icons.key_outlined),
          title: Text(
            demo
                ? left == 0
                      ? 'نسخة تجريبية: اليوم آخر يوم'
                      : 'نسخة تجريبية: الأيام الباقية $left'
                : soon
                ? 'ينتهي الاشتراك بعد $left يوم'
                : licenseStatusText(service),
          ),
          trailing: demo ? null : const Icon(Icons.chevron_left),
          onTap: demo
              ? null
              : () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => ActivationScreen(service: service),
                  ),
                ),
        ),
      );
    },
  );
}
