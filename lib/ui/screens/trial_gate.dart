import 'package:material_ui/material_ui.dart';

import '../../core/demo_build.dart';
import '../../license/license_service.dart';
import '../theme.dart';
import '../widgets/demo_stop.dart';
import '../widgets/design.dart';
import '../widgets/entry_page.dart';
import 'activation_screen.dart';

/// تغطي كل شاشات النسخة التجريبية قبل الكود، وبعد انتهاء مدته، وما دامت ساعة
/// الجهاز متأخرة.
class TrialGate extends StatelessWidget {
  const TrialGate({
    super.key,
    required this.service,
    required this.onActivated,
    this.contact = demoContact,
  });
  final LicenseService service;
  final VoidCallback onActivated;
  final String contact;

  @override
  Widget build(BuildContext context) => Overlay.wrap(
    // فوق Navigator التطبيق، فيلزم الطبقة لتحديد النص ولصقه.
    child: service.clockBehind ? _wrongDate(context) : _askForCode(context),
  );

  Widget _wrongDate(BuildContext context) => EntryPage(
    title: 'تاريخ الجوال غير صحيح',
    message: 'صحّح التاريخ والوقت من إعدادات الجوال، ثم ارجع إلى البرنامج.',
    children: [
      FilledButton(onPressed: service.check, child: const Text('تحقق الآن')),
      const SizedBox(height: 12),
      Text(
        'إن كان التاريخ صحيحًا، شغّل الإنترنت ثم اضغط «تحقق الآن».',
        textAlign: TextAlign.center,
        style: context.texts.bodySmall,
      ),
      const SizedBox(height: 8),
    ],
  );

  Widget _askForCode(BuildContext context) {
    final ended = service.isReadOnly;
    final form = ActivationForm(
      service: service,
      request: 'طلب كود لتجربة البرنامج',
      send: 'إرسال الرقم',
      onDone: onActivated,
    );
    final call = contact.isEmpty
        ? const SizedBox.shrink()
        : Shelf(
            margin: const EdgeInsets.only(bottom: 12),
            divided: false,
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
            children: [
              Text('للتواصل', style: context.texts.bodySmall),
              DemoContact(contact: contact),
            ],
          );
    return EntryPage(
      logo: 104,
      title: ended ? 'انتهت الفترة التجريبية' : 'نسخة تجريبية',
      message: ended
          ? 'أعجبك البرنامج؟ تواصل معنا لتحصل على نسخة كاملة باسم صيدليتك '
                'وشعارها.'
          : 'أرسل رقم هذا الجهاز، ويصلك كود يفتح البرنامج.',
      // قبل التجربة يهمه الكود، وبعدها الرقم الذي يشتري منه.
      children: ended ? [call, form] : [form, call],
    );
  }
}
