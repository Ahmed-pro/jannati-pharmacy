import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/plural.dart';
import '../../license/license.dart';
import '../../license/license_service.dart';
import '../theme.dart';
import '../widgets/brand.dart';
import '../widgets/common.dart';
import '../widgets/entry_page.dart';

/// تظهر قبل أي شيء في تثبيت جديد، ومن الإعدادات والتنبيه لصيدلية تعمل.
class ActivationScreen extends StatelessWidget {
  const ActivationScreen({super.key, required this.service});
  final LicenseService service;

  @override
  Widget build(BuildContext context) {
    final inside = Navigator.of(context).canPop();
    return EntryPage(
      bar: inside ? 'تفعيل التطبيق' : null,
      logo: 104,
      message: licenseStatusText(service),
      children: [
        ActivationForm(
          service: service,
          request: 'طلب تفعيل $brandName',
          send: 'إرسال الرقم للمطوّر',
          onDone: () {
            if (inside) Navigator.of(context).pop();
          },
        ),
      ],
    );
  }
}

/// رقم الجهاز وزر إرساله، وخانة الكود.
class ActivationForm extends StatefulWidget {
  const ActivationForm({
    super.key,
    required this.service,
    required this.request,
    required this.send,
    required this.onDone,
  });
  final LicenseService service;

  /// أول سطر في رسالة إرسال رقم الجهاز.
  final String request;
  final String send;
  final VoidCallback onDone;

  @override
  State<ActivationForm> createState() => _ActivationFormState();
}

class _ActivationFormState extends State<ActivationForm> {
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
      widget.onDone();
    } on LicenseException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.texts;
    final device = widget.service.deviceCode;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Shelf(
          margin: EdgeInsets.zero,
          divided: false,
          padding: const EdgeInsets.all(16),
          children: [
            Text('رقم هذا الجهاز', style: t.bodySmall),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: SelectableText(
                device,
                textDirection: TextDirection.ltr,
                style: t.headlineMedium,
              ),
            ),
            const SizedBox(height: 10),
            OutlinedButton(
              onPressed: () => SharePlus.instance.share(
                ShareParams(text: '${widget.request}\nرقم الجهاز: $device'),
              ),
              child: Text(widget.send),
            ),
          ],
        ),
        Shelf(
          divided: false,
          padding: const EdgeInsets.all(16),
          children: [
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
            const SizedBox(height: 14),
            SaveButton(label: 'تفعيل', busy: _busy, onPressed: _activate),
            const SizedBox(height: 10),
            Text(
              'التفعيل والعمل لا يحتاجان إنترنت.',
              textAlign: TextAlign.center,
              style: t.bodySmall,
            ),
          ],
        ),
        const SizedBox(height: 8),
      ],
    );
  }
}

String licenseStatusText(LicenseService s) => switch (s.state) {
  LicenseState.none => 'أدخل كود التفعيل الخاص بصيدليتك',
  LicenseState.grace =>
    s.daysLeft == 0
        ? 'اليوم آخر يوم لإدخال كود التفعيل'
        : 'باقي ${daysText(s.daysLeft ?? 0)} لإدخال كود التفعيل',
  LicenseState.active =>
    s.license!.expiry == null
        ? 'مفعّل لـ ${s.license!.name}'
        : 'مفعّل لـ ${s.license!.name} حتى ${dateText(s.license!.expiry!)}',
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

  /// النسخة التجريبية: الأيام الباقية فقط، بلا فتح شاشة التفعيل.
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
      if (service.state == LicenseState.active &&
          (demo ? left == null : !soon)) {
        return const SizedBox.shrink();
      }
      final stop = service.isReadOnly;
      final t = tintColors(
        context,
        stop
            ? Tint.bad
            : demo
            ? Tint.info
            : Tint.warn,
      );
      return Material(
        color: t.soft,
        child: InkWell(
          onTap: demo
              ? null
              : () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => ActivationScreen(service: service),
                  ),
                ),
          child: Padding(
            padding: pagePadding(context, top: 10, bottom: 10),
            child: Row(
              children: [
                Icon(
                  stop ? Icons.lock_outline : Icons.key_outlined,
                  size: 20,
                  color: t.onSoft,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    demo
                        ? left == 0
                              ? 'نسخة تجريبية: اليوم آخر يوم'
                              : 'نسخة تجريبية: الأيام الباقية $left'
                        : soon
                        ? left == 0
                              ? 'ينتهي الاشتراك اليوم'
                              : 'ينتهي الاشتراك بعد ${afterWord(daysText(left))}'
                        : licenseStatusText(service),
                    style: context.texts.bodyMedium?.copyWith(
                      color: t.onSoft,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                if (!demo) Icon(Icons.chevron_right, color: t.onSoft),
              ],
            ),
          ),
        ),
      );
    },
  );
}
