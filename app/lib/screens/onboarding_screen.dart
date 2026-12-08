import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import '../providers/settings_provider.dart';
import '../services/calendar_service.dart';
import '../services/local_notification_service.dart';
import '../services/voice_service.dart';
import '../theme/app_colors.dart';
import '../widgets/iky_logo.dart';
import '../widgets/pressable.dart';

class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key});

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen>
    with WidgetsBindingObserver {
  final PageController _pageController = PageController();
  final TextEditingController _nameCtrl = TextEditingController();
  final TextEditingController _pronCtrl = TextEditingController();
  final TextEditingController _emailCtrl = TextEditingController();
  final TextEditingController _appPwdCtrl = TextEditingController();

  int _pageIndex = 0;
  static const int _totalPages = 6;
  bool _verifyingEmail = false;
  bool _signingInGoogle = false;
  bool _calendarBusy = false;
  bool _googleCalendarBusy = false;
  String? _calendarFeedback;
  bool _showAppPasswordForm = false;
  bool _hideAppPassword = true;
  String? _emailStatusMsg;
  bool _emailVerifiedOk = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Onboarding ALWAYS starts with empty name/personal fields (even when replayed).
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      context.read<SettingsProvider>().refreshCalendarAccess();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pageController.dispose();
    _nameCtrl.dispose();
    _pronCtrl.dispose();
    _emailCtrl.dispose();
    _appPwdCtrl.dispose();
    super.dispose();
  }

  void _nextPage() {
    if (_pageIndex == 1 && SettingsProvider.validateName(_nameCtrl.text) != null) {
      return;
    }
    if (_pageIndex < _totalPages - 1) {
      FocusScope.of(context).unfocus();
      _pageController.nextPage(
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic,
      );
    } else {
      _finish();
    }
  }

  Future<void> _finish() async {
    final name = _nameCtrl.text.trim();
    final pron = _pronCtrl.text.trim();
    await context.read<SettingsProvider>().completeOnboarding(
          name: name,
          pronunciation: pron,
        );
  }

  Future<void> _handleCalendarAllow() async {
    if (_calendarBusy) return;
    final settings = context.read<SettingsProvider>();
    setState(() {
      _calendarBusy = true;
      _calendarFeedback = null;
    });
    final res = await settings.requestCalendarAccessWithStatus();
    if (!mounted) return;
    setState(() {
      _calendarBusy = false;
    });
    if (res == CalendarPermResult.granted) {
      setState(() {
        _calendarFeedback =
            'Calendar connected (${settings.syncedCalendarsCount} synced)';
      });
    } else if (res == CalendarPermResult.permanentlyDenied) {
      setState(() {
        _calendarFeedback =
            'Calendar permission is turned off in Android Settings.';
      });
      await showDialog<void>(
        context: context,
        builder: (dCtx) => AlertDialog(
          title: const Text('Calendar permission needed'),
          content: const Text(
            'Android has blocked the Calendar prompt for Iky. Open App Settings -> Permissions -> Calendar and choose Allow.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dCtx),
              child: const Text('Not now'),
            ),
            ElevatedButton(
              onPressed: () async {
                Navigator.pop(dCtx);
                await settings.openPhoneAppSettings();
              },
              child: const Text('Open Settings'),
            ),
          ],
        ),
      );
    } else {
      setState(() {
        _calendarFeedback = 'Calendar access denied — tap Allow again anytime.';
      });
    }
  }

  Future<void> _handleGoogleCalendar() async {
    if (_googleCalendarBusy) return;
    final settings = context.read<SettingsProvider>();
    setState(() {
      _googleCalendarBusy = true;
      _calendarFeedback = null;
    });
    final res = await settings.enableGoogleCalendarRest();
    if (!mounted) return;
    setState(() {
      _googleCalendarBusy = false;
      _calendarFeedback = res.message;
    });
  }

  Future<void> _openGoogleAppPasswords() async {
    final uri = Uri.parse('https://myaccount.google.com/apppasswords');
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  Future<void> _connectGoogle() async {
    setState(() {
      _signingInGoogle = true;
      _emailStatusMsg = null;
    });
    final res = await context.read<SettingsProvider>().connectWithGoogle();
    if (!mounted) return;
    setState(() {
      _signingInGoogle = false;
      _emailVerifiedOk = res.ok;
      _emailStatusMsg = res.message;
      if (res.ok && res.email != null) {
        _emailCtrl.text = res.email!;
      }
    });
  }

  Future<void> _verifyEmail() async {
    setState(() {
      _verifyingEmail = true;
      _emailStatusMsg = null;
    });
    final res = await context.read<SettingsProvider>().verifyAndLinkEmail(
          _emailCtrl.text,
          _appPwdCtrl.text,
        );
    if (!mounted) return;
    setState(() {
      _verifyingEmail = false;
      _emailVerifiedOk = res['ok'] == true;
      _emailStatusMsg = (res['message'] ?? '').toString();
    });
  }

  @override
  Widget build(BuildContext context) {
    final pal = IkyPalette.of(context);
    final settings = context.watch<SettingsProvider>();
    final localNotif = context.watch<LocalNotificationService?>();
    final voiceService = context.watch<VoiceService>();
    final cleanName = _nameCtrl.text.trim();
    final cleanPron = _pronCtrl.text.trim();
    final spokenName = cleanPron.isNotEmpty ? cleanPron : cleanName;
    final nameError = SettingsProvider.validateName(_nameCtrl.text);
    final isNameStep = _pageIndex == 1;
    final continueDisabled = isNameStep && nameError != null;
    final showSkip = _pageIndex != 1 && _pageIndex < _totalPages - 1;

    return PopScope(
      canPop: _pageIndex == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _pageIndex > 0) {
          _pageController.previousPage(
            duration: const Duration(milliseconds: 240),
            curve: Curves.easeOutCubic,
          );
        }
      },
      child: Scaffold(
        backgroundColor: pal.bg,
      body: SafeArea(
        child: Column(
          children: [
            // Progress bar & Skip button
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 14, 16, 4),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: List.generate(_totalPages, (idx) {
                      final active = idx == _pageIndex;
                      final done = idx < _pageIndex;
                      return AnimatedContainer(
                        duration: const Duration(milliseconds: 240),
                        margin: const EdgeInsets.only(right: 6),
                        width: active ? 24 : 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: active
                              ? pal.pillBg
                              : (done ? AppColors.pastelTeal : pal.border),
                          borderRadius: BorderRadius.circular(10),
                        ),
                      );
                    }),
                  ),
                  if (showSkip)
                    TextButton(
                      onPressed: _finish,
                      child: Text(
                        'Skip',
                        style: TextStyle(
                          color: pal.textSecondary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    )
                  else
                    const SizedBox(width: 48, height: 36),
                ],
              ),
            ),

            Expanded(
              child: PageView(
                controller: _pageController,
                physics: continueDisabled
                    ? const NeverScrollableScrollPhysics()
                    : null,
                onPageChanged: (i) => setState(() => _pageIndex = i),
                children: [
                  // 1. Welcome
                  _wrap(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const IkyLogo(size: 104)
                            .animate()
                            .scale(
                              begin: const Offset(0.84, 0.84),
                              duration: 420.ms,
                              curve: Curves.easeOutBack,
                            )
                            .fadeIn(duration: 300.ms),
                        const SizedBox(height: 28),
                        Text(
                          'Meet Iky',
                          style: TextStyle(
                            fontSize: 32,
                            fontWeight: FontWeight.w700,
                            color: pal.textPrimary,
                            letterSpacing: -0.6,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          'Your calm, sharp personal assistant — for briefings, tasks, spoken reminders, email, and your daily calendar.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 15.5,
                            color: pal.textSecondary,
                            height: 1.5,
                          ),
                        ),
                      ],
                    ),
                  ),

                  // 2. Your Name (required, starts empty, with optional pronunciation)
                  _wrap(
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const SizedBox(height: 28),
                          Text(
                            'What should I call you?',
                            style: TextStyle(
                              fontSize: 28,
                              fontWeight: FontWeight.w700,
                              color: pal.textPrimary,
                              letterSpacing: -0.5,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            'Used across your greetings, briefings, and spoken reminders.',
                            style: TextStyle(
                              fontSize: 14.5,
                              color: pal.textSecondary,
                            ),
                          ),
                          const SizedBox(height: 22),
                          TextField(
                            controller: _nameCtrl,
                            textCapitalization: TextCapitalization.words,
                            maxLength: 24,
                            onChanged: (_) => setState(() {}),
                            decoration: InputDecoration(
                              labelText: 'Your name',
                              hintText: 'Enter your name',
                              errorText: _nameCtrl.text.isNotEmpty
                                  ? nameError
                                  : null,
                              prefixIcon:
                                  const Icon(Icons.person_outline_rounded),
                              suffixIcon: _nameCtrl.text.isNotEmpty
                                  ? IconButton(
                                      tooltip: 'Clear name',
                                      icon: const Icon(Icons.close_rounded),
                                      onPressed: () {
                                        _nameCtrl.clear();
                                        setState(() {});
                                      },
                                    )
                                  : null,
                            ),
                          ),
                          const SizedBox(height: 12),
                          TextField(
                            controller: _pronCtrl,
                            maxLength: 36,
                            onChanged: (_) => setState(() {}),
                            decoration: InputDecoration(
                              labelText: 'Pronunciation (optional)',
                              hintText: 'e.g. Sah-koo-tah',
                              prefixIcon: const Icon(Icons.record_voice_over_outlined),
                              suffixIcon: TextButton.icon(
                                onPressed: spokenName.isEmpty
                                    ? null
                                    : () => voiceService.speak(
                                          "Hello $spokenName, I'm Iky.",
                                          isPreview: true,
                                        ),
                                icon: const Icon(Icons.volume_up_outlined,
                                    size: 18),
                                label: const Text('Hear it'),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                  // 3. Link your email (Google Sign-In primary + App Password fallback)
                  _wrap(
                    child: SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const SizedBox(height: 8),
                          Text(
                            'Link your email',
                            style: TextStyle(
                              fontSize: 27,
                              fontWeight: FontWeight.w700,
                              color: pal.textPrimary,
                              letterSpacing: -0.4,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'Let Iky summarize unread mail and draft replies for you. You can skip this and link later.',
                            style: TextStyle(
                              fontSize: 14,
                              color: pal.textSecondary,
                              height: 1.45,
                            ),
                          ),
                          const SizedBox(height: 20),
                          SizedBox(
                            width: double.infinity,
                            child: ElevatedButton.icon(
                              onPressed:
                                  _signingInGoogle ? null : _connectGoogle,
                              style: ElevatedButton.styleFrom(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 15),
                              ),
                              icon: const Icon(Icons.g_mobiledata_rounded,
                                  size: 26),
                              label: Text(
                                _signingInGoogle
                                    ? 'Connecting to Google...'
                                    : settings.emailConnected
                                        ? 'Google Connected (${settings.emailAddress}) ✓'
                                        : 'Continue with Google',
                                style: const TextStyle(
                                  fontSize: 15.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                          Center(
                            child: TextButton.icon(
                              onPressed: () => setState(() {
                                _showAppPasswordForm = !_showAppPasswordForm;
                              }),
                              icon: Icon(
                                _showAppPasswordForm
                                    ? Icons.expand_less_rounded
                                    : Icons.expand_more_rounded,
                                size: 18,
                              ),
                              label: const Text('Use an app password instead'),
                            ),
                          ),
                          if (_showAppPasswordForm) ...[
                            const SizedBox(height: 8),
                            Container(
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                color: pal.yellowTint,
                                borderRadius: BorderRadius.circular(18),
                                border: Border.all(color: pal.border),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Create a 16-letter Google App Password named "Iky", then paste it below.',
                                    style: TextStyle(
                                      fontSize: 13,
                                      color: pal.textSecondary,
                                      height: 1.4,
                                    ),
                                  ),
                                  const SizedBox(height: 10),
                                  SizedBox(
                                    width: double.infinity,
                                    child: OutlinedButton.icon(
                                      onPressed: _openGoogleAppPasswords,
                                      icon: const Icon(
                                          Icons.open_in_new_rounded,
                                          size: 16),
                                      label: const Text(
                                          'Open Google App Passwords'),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 12),
                            TextField(
                              controller: _emailCtrl,
                              keyboardType: TextInputType.emailAddress,
                              decoration: const InputDecoration(
                                labelText: 'Gmail address',
                                hintText: 'you@gmail.com',
                                prefixIcon: Icon(Icons.mail_outline_rounded),
                              ),
                            ),
                            const SizedBox(height: 12),
                            TextField(
                              controller: _appPwdCtrl,
                              obscureText: _hideAppPassword,
                              decoration: InputDecoration(
                                labelText: '16-character App Password',
                                hintText: _emailVerifiedOk
                                    ? 'Verified & saved'
                                    : 'xxxx xxxx xxxx xxxx',
                                prefixIcon: const Icon(Icons.key_rounded),
                                suffixIcon: IconButton(
                                  tooltip: _hideAppPassword ? 'Show' : 'Hide',
                                  icon: Icon(
                                    _hideAppPassword
                                        ? Icons.visibility_outlined
                                        : Icons.visibility_off_outlined,
                                  ),
                                  onPressed: () => setState(() {
                                    _hideAppPassword = !_hideAppPassword;
                                  }),
                                ),
                              ),
                            ),
                            const SizedBox(height: 12),
                            SizedBox(
                              width: double.infinity,
                              child: OutlinedButton.icon(
                                onPressed:
                                    _verifyingEmail ? null : _verifyEmail,
                                icon: Icon(
                                  _emailVerifiedOk
                                      ? Icons.check_circle_rounded
                                      : Icons.verified_outlined,
                                  size: 18,
                                ),
                                label: Text(_verifyingEmail
                                    ? 'Verifying...'
                                    : 'Verify & Link'),
                              ),
                            ),
                          ],
                          if (_emailStatusMsg != null) ...[
                            const SizedBox(height: 12),
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: _emailVerifiedOk
                                    ? pal.tealTint
                                    : pal.coralTint,
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    _emailStatusMsg!,
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                      color: pal.textPrimary,
                                    ),
                                  ),
                                  if (!_emailVerifiedOk && !_signingInGoogle) ...[
                                    const SizedBox(height: 8),
                                    Row(
                                      children: [
                                        TextButton.icon(
                                          onPressed: _connectGoogle,
                                          icon: const Icon(Icons.refresh_rounded,
                                              size: 16),
                                          label: const Text('Retry'),
                                        ),
                                        if (!_showAppPasswordForm)
                                          TextButton(
                                            onPressed: () => setState(() {
                                              _showAppPasswordForm = true;
                                            }),
                                            child: const Text(
                                                'Use app password instead'),
                                          ),
                                      ],
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),

                  // 4. Calendar (Phone's synced Google Calendar)
                  _wrap(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: pal.tealTint,
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            Icons.calendar_month_rounded,
                            size: 36,
                            color: pal.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 22),
                        Text(
                          'See your day at a glance',
                          style: TextStyle(
                            fontSize: 27,
                            fontWeight: FontWeight.w700,
                            color: pal.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          "Iky reads events directly from the Google Calendar already synced to your phone — no extra logins needed.",
                          style: TextStyle(
                            fontSize: 14.5,
                            color: pal.textSecondary,
                            height: 1.5,
                          ),
                        ),
                        const SizedBox(height: 22),
                        SizedBox(
                          width: double.infinity,
                          child: OutlinedButton.icon(
                            onPressed: _calendarBusy ? null : _handleCalendarAllow,
                            style: settings.calendarConnected
                                ? OutlinedButton.styleFrom(
                                    backgroundColor: pal.tealTint,
                                    side: const BorderSide(
                                        color: AppColors.pastelTeal),
                                  )
                                : null,
                            icon: _calendarBusy
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 2),
                                  )
                                : Icon(
                                    settings.calendarDeviceGranted
                                        ? Icons.check_circle_rounded
                                        : Icons.calendar_today_rounded,
                                    color: settings.calendarDeviceGranted
                                        ? AppColors.statusActive
                                        : pal.textPrimary,
                                  ),
                            label: Text(
                              _calendarBusy
                                  ? 'Requesting permission...'
                                  : settings.calendarDeviceGranted
                                      ? 'Calendar Connected (${settings.syncedCalendarsCount} synced) ✓'
                                      : settings.calendarPermanentlyDenied
                                          ? 'Open Calendar Settings'
                                          : 'Allow Calendar Access',
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                        SizedBox(
                          width: double.infinity,
                          child: TextButton.icon(
                            onPressed: _googleCalendarBusy
                                ? null
                                : _handleGoogleCalendar,
                            icon: _googleCalendarBusy
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 2),
                                  )
                                : Icon(
                                    settings.googleCalendarConnected
                                        ? Icons.check_circle_rounded
                                        : Icons.g_mobiledata_rounded,
                                    color: settings.googleCalendarConnected
                                        ? AppColors.statusActive
                                        : pal.textPrimary,
                                  ),
                            label: Text(
                              settings.googleCalendarConnected
                                  ? 'Google Calendar Connected ✓'
                                  : 'Use my Google Calendar',
                            ),
                          ),
                        ),
                        if (_calendarFeedback != null) ...[
                          const SizedBox(height: 10),
                          Text(
                            _calendarFeedback!,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: settings.calendarConnected
                                  ? AppColors.statusActive
                                  : pal.textSecondary,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),

                  // 5. Permissions + Optional App Lock
                  _wrap(
                    child: SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const SizedBox(height: 8),
                          Text(
                            'Permissions',
                            style: TextStyle(
                              fontSize: 27,
                              fontWeight: FontWeight.w700,
                              color: pal.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Allow these so Iky can speak reminders when the screen is off and hear your voice.',
                            style: TextStyle(
                              fontSize: 14,
                              color: pal.textSecondary,
                              height: 1.4,
                            ),
                          ),
                          const SizedBox(height: 14),
                          _permRow(
                            pal,
                            'Notifications',
                            'Show reminders & morning alerts',
                            localNotif?.notificationsGranted ?? false,
                            () => localNotif?.requestSinglePermission(
                                Permission.notification),
                          ),
                          _permRow(
                            pal,
                            'Exact Reminders',
                            'Fire spoken alerts right on the minute',
                            localNotif?.exactAlarmsGranted ?? false,
                            () => localNotif?.requestSinglePermission(
                                Permission.scheduleExactAlarm),
                          ),
                          _permRow(
                            pal,
                            'Microphone',
                            'Talk to Iky hands-free',
                            localNotif?.microphoneGranted ?? false,
                            () => localNotif?.requestSinglePermission(
                                Permission.microphone),
                          ),
                          _permRow(
                            pal,
                            'Calendar',
                            'Read your synced events',
                            settings.calendarConnected,
                            _handleCalendarAllow,
                          ),
                          _permRow(
                            pal,
                            'Unrestricted Battery',
                            'Keep spoken alarms reliable while closed',
                            localNotif?.batteryOptIgnored ?? false,
                            () => localNotif?.requestSinglePermission(
                                Permission.ignoreBatteryOptimizations),
                          ),
                          const SizedBox(height: 10),
                          Material(
                            color: pal.card,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(18),
                              side: BorderSide(color: pal.border),
                            ),
                            child: SwitchListTile(
                              title: Text(
                                'Lock Iky with fingerprint / PIN',
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: pal.textPrimary,
                                ),
                              ),
                              value: settings.appLockEnabled,
                              onChanged: (v) => settings.toggleAppLock(v),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                  // 6. Voice Preview
                  _wrap(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          "Pick Iky's voice",
                          style: TextStyle(
                            fontSize: 27,
                            fontWeight: FontWeight.w700,
                            color: pal.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Tap any voice to preview how your briefings sound.',
                          style: TextStyle(
                            fontSize: 14,
                            color: pal.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 18),
                        ...VoiceService.curatedVoices.map((v) {
                          final selected = voiceService.selectedVoiceId == v.id;
                          return Container(
                            margin: const EdgeInsets.only(bottom: 10),
                            decoration: BoxDecoration(
                              color: selected ? pal.tealTint : pal.card,
                              borderRadius: BorderRadius.circular(18),
                              border: Border.all(
                                color: selected
                                    ? AppColors.pastelTeal
                                    : pal.border,
                                width: selected ? 1.5 : 1,
                              ),
                            ),
                            child: Pressable(
                              onTap: () => voiceService.selectVoice(v.id),
                              borderRadius: BorderRadius.circular(18),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 16, vertical: 14),
                                child: Row(
                                  children: [
                                    Icon(
                                      selected
                                          ? Icons.radio_button_checked_rounded
                                          : Icons.radio_button_off_rounded,
                                      color: selected
                                          ? AppColors.statusActive
                                          : pal.textTertiary,
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            v.name,
                                            style: TextStyle(
                                              fontSize: 15.5,
                                              fontWeight: FontWeight.w700,
                                              color: pal.textPrimary,
                                            ),
                                          ),
                                          Text(
                                            v.description,
                                            style: TextStyle(
                                              fontSize: 12.5,
                                              color: pal.textSecondary,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        }),
                        const SizedBox(height: 8),
                        SizedBox(
                          width: double.infinity,
                          child: OutlinedButton.icon(
                            onPressed: () {
                              final speechLine = spokenName.isNotEmpty
                                  ? "Hello $spokenName, I'm Iky. Ready whenever you are."
                                  : "Hello, I'm Iky. Ready whenever you are.";
                              voiceService.speak(speechLine, isPreview: true);
                            },
                            icon: Icon(voiceService.isSpeaking
                                ? Icons.graphic_eq_rounded
                                : Icons.play_arrow_rounded),
                            label: Text(voiceService.isSpeaking
                                ? 'Speaking...'
                                : (cleanName.isNotEmpty
                                    ? 'Preview "Hello $cleanName, I\'m Iky."'
                                    : 'Preview "Hello, I\'m Iky."')),
                          ),
                        ),
                        if (voiceService.unavailableMessage != null) ...[
                          const SizedBox(height: 10),
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(11),
                            decoration: BoxDecoration(
                              color: pal.yellowTint,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: pal.border),
                            ),
                            child: Text(
                              voiceService.unavailableMessage!,
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: pal.textPrimary,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),

            Padding(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 22),
              child: Pressable(
                onTap: continueDisabled
                    ? null
                    : () {
                        HapticFeedback.lightImpact();
                        _nextPage();
                      },
                borderRadius: BorderRadius.circular(30),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  decoration: BoxDecoration(
                    color: continueDisabled
                        ? pal.cardSubtle
                        : pal.pillBg,
                    borderRadius: BorderRadius.circular(30),
                  ),
                  child: Center(
                    child: Text(
                      _pageIndex < _totalPages - 1 ? 'Continue' : 'Start Using Iky',
                      style: TextStyle(
                        color: continueDisabled
                            ? pal.textTertiary
                            : pal.pillFg,
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
    );
  }

  Widget _wrap({required Widget child}) =>
      Padding(padding: const EdgeInsets.symmetric(horizontal: 24), child: child);

  Widget _permRow(
    IkyPalette pal,
    String title,
    String sub,
    bool granted,
    VoidCallback onTap,
  ) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: granted ? pal.tealTint : pal.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: pal.border),
      ),
      child: Row(
        children: [
          Icon(
            granted ? Icons.check_circle_rounded : Icons.circle_outlined,
            color: granted ? AppColors.statusActive : pal.textTertiary,
            size: 20,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    style: TextStyle(
                        fontWeight: FontWeight.w600, color: pal.textPrimary)),
                Text(sub,
                    style:
                        TextStyle(fontSize: 12, color: pal.textSecondary)),
              ],
            ),
          ),
          if (!granted)
            TextButton(
              onPressed: onTap,
              child: const Text('Allow'),
            ),
        ],
      ),
    );
  }
}
