import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import '../providers/chat_provider.dart';
import '../providers/settings_provider.dart';
import '../providers/task_provider.dart';
import '../services/app_updater_service.dart';
import '../services/calendar_service.dart';
import '../services/diagnostic_log_service.dart';
import '../services/local_db_service.dart';
import '../services/local_notification_service.dart';
import '../services/voice_service.dart';
import '../theme/app_colors.dart';
import '../utils/time_formatter.dart';
import '../widgets/iky_logo.dart';
import '../widgets/pressable.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen>
    with WidgetsBindingObserver {
  String? _statusFeedback;
  String? _calendarFeedback;
  bool _calendarBusy = false;
  bool _googleCalendarBusy = false;
  int _versionTapCount = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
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
    super.dispose();
  }

  void _showEditProfileSheet(BuildContext context, IkyPalette pal) {
    final settings = context.read<SettingsProvider>();
    final voice = context.read<VoiceService>();
    final nameCtrl = TextEditingController(text: settings.userName);
    final pronCtrl = TextEditingController(text: settings.userPronunciation);

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: pal.bg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModal) {
          final nameErr = SettingsProvider.validateName(nameCtrl.text);
          final canSave = nameErr == null;
          final spokenPreview = pronCtrl.text.trim().isNotEmpty
              ? pronCtrl.text.trim()
              : nameCtrl.text.trim();
          return Padding(
            padding: EdgeInsets.fromLTRB(
              22,
              20,
              22,
              20 + MediaQuery.of(context).viewInsets.bottom,
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Edit Profile',
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      color: pal.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Update the name Iky uses across briefings, chats, and voice alerts.',
                    style: TextStyle(fontSize: 13.5, color: pal.textSecondary),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: nameCtrl,
                    autofocus: true,
                    maxLength: 24,
                    textCapitalization: TextCapitalization.words,
                    onChanged: (_) => setModal(() {}),
                    decoration: InputDecoration(
                      labelText: 'Your name',
                      hintText: 'Enter your name',
                      errorText: nameCtrl.text.isNotEmpty || settings.userName.isNotEmpty
                          ? nameErr
                          : null,
                      prefixIcon: const Icon(Icons.person_outline_rounded),
                      suffixIcon: nameCtrl.text.isNotEmpty
                          ? IconButton(
                              tooltip: 'Clear',
                              icon: const Icon(Icons.close_rounded),
                              onPressed: () {
                                nameCtrl.clear();
                                setModal(() {});
                              },
                            )
                          : null,
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: pronCtrl,
                    maxLength: 36,
                    onChanged: (_) => setModal(() {}),
                    decoration: InputDecoration(
                      labelText: 'Pronunciation (optional)',
                      hintText: 'e.g. Sah-koo-tah',
                      prefixIcon: const Icon(Icons.record_voice_over_outlined),
                      suffixIcon: TextButton.icon(
                        onPressed: spokenPreview.isEmpty
                            ? null
                            : () => voice.speak(
                                  "Hello $spokenPreview, I'm Iky.",
                                  isPreview: true,
                                ),
                        icon: const Icon(Icons.volume_up_outlined, size: 18),
                        label: const Text('Hear it'),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () => Navigator.pop(ctx),
                          child: const Text('Cancel'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: ElevatedButton(
                          onPressed: !canSave
                              ? null
                              : () async {
                                  final savedName = nameCtrl.text.trim();
                                  await settings.setProfileName(
                                    name: savedName,
                                    pronunciation: pronCtrl.text,
                                  );
                                  if (ctx.mounted) Navigator.pop(ctx);
                                  if (mounted) {
                                    ScaffoldMessenger.of(this.context)
                                        .showSnackBar(
                                      SnackBar(
                                        content: Text(
                                            "Done - I'll call you $savedName"),
                                      ),
                                    );
                                  }
                                },
                          child: const Text('Save'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  void _showDiagnosticLogSheet(BuildContext context, IkyPalette pal) {
    final db = context.read<LocalDbService?>();
    bool showAudit = false;
    List<Map<String, dynamic>> auditRows = [];
    bool loadedAudit = false;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: pal.bg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModal) {
          final entries = DiagnosticLogService.instance.entries;
          return SizedBox(
            height: MediaQuery.of(context).size.height * 0.74,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(22, 18, 12, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Diagnostic & Task Audit',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            color: pal.textPrimary,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: () {
                          final text = showAudit
                              ? auditRows.map((e) => e.toString()).join('\n')
                              : entries.map((e) => e.formatted).join('\n');
                          Clipboard.setData(ClipboardData(text: text));
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('Copied to clipboard')),
                          );
                        },
                        child: const Text('Copy'),
                      ),
                      TextButton(
                        onPressed: () async {
                          await DiagnosticLogService.instance.clear();
                          setModal(() {});
                        },
                        child: const Text('Clear log'),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 0, 18, 8),
                  child: Row(
                    children: [
                      ChoiceChip(
                        showCheckmark: false,
                        label: const Text('Diagnostic Log'),
                        selected: !showAudit,
                        onSelected: (_) => setModal(() => showAudit = false),
                      ),
                      const SizedBox(width: 8),
                      ChoiceChip(
                        showCheckmark: false,
                        label: const Text('Task History'),
                        selected: showAudit,
                        onSelected: (_) async {
                          if (!loadedAudit && db != null) {
                            auditRows = await db.listTaskAuditLogs();
                            loadedAudit = true;
                          }
                          setModal(() => showAudit = true);
                        },
                      ),
                    ],
                  ),
                ),
                Divider(height: 1, color: pal.border),
                Expanded(
                  child: showAudit
                      ? (auditRows.isEmpty
                          ? Center(
                              child: Text('No task audit events yet.',
                                  style: TextStyle(color: pal.textSecondary)),
                            )
                          : ListView.separated(
                              padding: const EdgeInsets.all(16),
                              itemCount: auditRows.length,
                              separatorBuilder: (_, __) =>
                                  Divider(height: 12, color: pal.border),
                              itemBuilder: (_, idx) {
                                final r = auditRows[idx];
                                return Text(
                                  '[${r['timestamp']}] ${r['action']} "${r['title']}" (${r['task_id']}) by ${r['caller']} ${r['reason']}',
                                  style: TextStyle(
                                    fontFamily: 'monospace',
                                    fontSize: 12,
                                    color: pal.textPrimary,
                                  ),
                                );
                              },
                            ))
                      : (entries.isEmpty
                          ? Center(
                              child: Text(
                                'No logged events yet.',
                                style: TextStyle(color: pal.textSecondary),
                              ),
                            )
                          : ListView.separated(
                              padding: const EdgeInsets.all(16),
                              itemCount: entries.length,
                              separatorBuilder: (_, __) =>
                                  Divider(height: 12, color: pal.border),
                              itemBuilder: (_, idx) => Text(
                                entries[idx].formatted,
                                style: TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 12,
                                  color: pal.textPrimary,
                                ),
                              ),
                            )),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Future<void> _handleCalendarTap(SettingsProvider settings) async {
    if (_calendarBusy) return;
    setState(() {
      _calendarBusy = true;
      _calendarFeedback = null;
    });
    final res = await settings.requestCalendarAccessWithStatus();
    if (!mounted) return;
    setState(() => _calendarBusy = false);
    if (res == CalendarPermResult.granted) {
      setState(() {
        _calendarFeedback =
            'Calendar synced (${settings.syncedCalendarsCount} calendars)';
      });
    } else if (res == CalendarPermResult.permanentlyDenied) {
      setState(() {
        _calendarFeedback = 'Blocked in Android Settings — tap Open Settings';
      });
      await showDialog<void>(
        context: context,
        builder: (dCtx) => AlertDialog(
          title: const Text('Calendar permission needed'),
          content: const Text(
            'Android disabled the prompt for Iky. Open App Settings -> Permissions -> Calendar and allow access.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dCtx),
              child: const Text('Cancel'),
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
        _calendarFeedback = 'Calendar access denied — tap Allow again anytime';
      });
    }
  }

  Future<void> _handleGoogleCalendarTap(SettingsProvider settings) async {
    if (_googleCalendarBusy) return;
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

  void _showEmailLinkDialog(BuildContext context, IkyPalette pal) {
    final settings = context.read<SettingsProvider>();
    final emailCtrl = TextEditingController(text: settings.emailAddress);
    final pwdCtrl = TextEditingController();
    bool checking = false;
    bool signingGoogle = false;
    bool showAppPassword = false;
    bool hidePassword = true;
    String? feedback;
    bool ok = false;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: pal.bg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModal) => Padding(
          padding: EdgeInsets.fromLTRB(
            22,
            20,
            22,
            20 + MediaQuery.of(context).viewInsets.bottom,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Connect Gmail',
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                    color: pal.textPrimary,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'Sign in with Google for instant inbox summaries and replies.',
                  style: TextStyle(fontSize: 13.5, color: pal.textSecondary),
                ),
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    onPressed: signingGoogle
                        ? null
                        : () async {
                            setModal(() {
                              signingGoogle = true;
                              feedback = null;
                            });
                            final res = await settings.connectWithGoogle();
                            setModal(() {
                              signingGoogle = false;
                              ok = res.ok;
                              feedback = res.message;
                            });
                            if (res.ok && ctx.mounted) {
                              await Future.delayed(
                                  const Duration(milliseconds: 600));
                              if (ctx.mounted) Navigator.pop(ctx);
                            }
                          },
                    icon: const Icon(Icons.g_mobiledata_rounded, size: 24),
                    label: Text(signingGoogle
                        ? 'Connecting...'
                        : 'Continue with Google'),
                  ),
                ),
                const SizedBox(height: 8),
                Center(
                  child: TextButton.icon(
                    onPressed: () =>
                        setModal(() => showAppPassword = !showAppPassword),
                    icon: Icon(
                      showAppPassword
                          ? Icons.expand_less_rounded
                          : Icons.expand_more_rounded,
                      size: 18,
                    ),
                    label: const Text('Use an app password instead'),
                  ),
                ),
                if (showAppPassword) ...[
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: () => launchUrl(
                      Uri.parse('https://myaccount.google.com/apppasswords'),
                      mode: LaunchMode.externalApplication,
                    ),
                    icon: const Icon(Icons.open_in_new_rounded, size: 16),
                    label: const Text('Open Google App Passwords'),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: emailCtrl,
                    keyboardType: TextInputType.emailAddress,
                    decoration: const InputDecoration(
                      labelText: 'Gmail address',
                      hintText: 'you@gmail.com',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: pwdCtrl,
                    obscureText: hidePassword,
                    decoration: InputDecoration(
                      labelText: '16-character App Password',
                      hintText: 'xxxx xxxx xxxx xxxx',
                      suffixIcon: IconButton(
                        tooltip: hidePassword ? 'Show' : 'Hide',
                        icon: Icon(
                          hidePassword
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined,
                        ),
                        onPressed: () =>
                            setModal(() => hidePassword = !hidePassword),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton(
                      onPressed: checking
                          ? null
                          : () async {
                              setModal(() => checking = true);
                              final res = await settings.verifyAndLinkEmail(
                                emailCtrl.text,
                                pwdCtrl.text,
                              );
                              setModal(() {
                                checking = false;
                                ok = res['ok'] == true;
                                feedback = (res['message'] ?? '').toString();
                              });
                              if (ok && ctx.mounted) {
                                await Future.delayed(
                                    const Duration(milliseconds: 600));
                                if (ctx.mounted) Navigator.pop(ctx);
                              }
                            },
                      child: Text(checking ? 'Verifying...' : 'Verify & Save'),
                    ),
                  ),
                ],
                if (feedback != null) ...[
                  const SizedBox(height: 10),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(11),
                    decoration: BoxDecoration(
                      color: ok ? pal.tealTint : pal.coralTint,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          feedback!,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: pal.textPrimary,
                          ),
                        ),
                        if (!ok && !signingGoogle) ...[
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              TextButton.icon(
                                onPressed: () async {
                                  setModal(() {
                                    signingGoogle = true;
                                    feedback = null;
                                  });
                                  final res = await settings.connectWithGoogle();
                                  setModal(() {
                                    signingGoogle = false;
                                    ok = res.ok;
                                    feedback = res.message;
                                  });
                                  if (res.ok && ctx.mounted) {
                                    await Future.delayed(
                                        const Duration(milliseconds: 600));
                                    if (ctx.mounted) Navigator.pop(ctx);
                                  }
                                },
                                icon: const Icon(Icons.refresh_rounded, size: 16),
                                label: const Text('Retry'),
                              ),
                              if (!showAppPassword)
                                TextButton(
                                  onPressed: () =>
                                      setModal(() => showAppPassword = true),
                                  child: const Text('Use app password instead'),
                                ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
                if (settings.emailConnected) ...[
                  const SizedBox(height: 12),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: () async {
                        await settings.disconnectEmail();
                        if (ctx.mounted) Navigator.pop(ctx);
                      },
                      child: const Text('Disconnect',
                          style: TextStyle(color: AppColors.danger)),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pal = IkyPalette.of(context);
    final voice = context.watch<VoiceService>();
    final settings = context.watch<SettingsProvider>();
    final localNotif = context.watch<LocalNotificationService?>();
    final updater = context.watch<AppUpdaterService?>();
    final chat = context.read<ChatProvider>();
    final cleanDisplayName = settings.userName.trim();
    final avatarInitial =
        cleanDisplayName.isNotEmpty ? cleanDisplayName[0].toUpperCase() : 'I';

    return Scaffold(
      backgroundColor: pal.bg,
      appBar: AppBar(
        title: Text(
          'Settings',
          style: TextStyle(
            fontSize: 24,
            fontWeight: FontWeight.w700,
            color: pal.textPrimary,
            letterSpacing: -0.4,
          ),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        children: [
          // 1. PROFILE
          _sectionTitle(pal, 'Profile'),
          _card(
            pal,
            child: Column(
              children: [
                Row(
                  children: [
                    Container(
                      width: 52,
                      height: 52,
                      decoration: BoxDecoration(
                        color: AppColors.pastelTeal,
                        shape: BoxShape.circle,
                        border: Border.all(color: pal.border, width: 1.5),
                      ),
                      child: Center(
                        child: Text(
                          avatarInitial,
                          style: const TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w700,
                            color: AppColors.blackPill,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            cleanDisplayName.isNotEmpty
                                ? cleanDisplayName
                                : 'Your name not set',
                            style: TextStyle(
                              fontSize: 19,
                              fontWeight: FontWeight.w700,
                              color: cleanDisplayName.isNotEmpty
                                  ? pal.textPrimary
                                  : pal.textSecondary,
                            ),
                          ),
                          if (settings.userPronunciation.isNotEmpty)
                            Text(
                              'Pronounced: "${settings.userPronunciation}"',
                              style: TextStyle(
                                fontSize: 12.5,
                                color: pal.textSecondary,
                              ),
                            ),
                        ],
                      ),
                    ),
                    OutlinedButton(
                      onPressed: () => _showEditProfileSheet(context, pal),
                      child: const Text('Edit'),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Material(
                  color: pal.cardSubtle,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16)),
                  child: ListTile(
                    leading: const Icon(Icons.wb_sunny_outlined),
                    title: const Text('Morning Briefing Time',
                        style: TextStyle(fontWeight: FontWeight.w600)),
                    trailing: Text(
                      TimeFormatter.formatTimeOfDay(
                        settings.briefingTime,
                        use24Hour: settings.use24HourFormat,
                      ),
                      style: const TextStyle(
                          fontWeight: FontWeight.w700, fontSize: 15),
                    ),
                    onTap: () async {
                      final picked = await showTimePicker(
                        context: context,
                        initialTime: settings.briefingTime,
                        builder: (pCtx, child) => MediaQuery(
                          data: MediaQuery.of(pCtx).copyWith(
                            alwaysUse24HourFormat: settings.use24HourFormat,
                          ),
                          child: child ?? const SizedBox.shrink(),
                        ),
                      );
                      if (picked != null) {
                        await settings.setBriefingTime(picked);
                      }
                    },
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 22),

          // 2. VOICE
          _sectionTitle(pal, 'Voice'),
          _card(
            pal,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Material(
                  color: Colors.transparent,
                  child: SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      'Read my updates aloud',
                      style: TextStyle(
                          fontWeight: FontWeight.w600, color: pal.textPrimary),
                    ),
                    subtitle: Text(
                      'Speaks replies & morning briefings automatically',
                      style: TextStyle(fontSize: 12.5, color: pal.textSecondary),
                    ),
                    value: voice.readUpdatesAloud,
                    onChanged: voice.toggleReadUpdatesAloud,
                  ),
                ),
                Divider(color: pal.border, height: 22),
                Text(
                  "Choose Iky's Voice",
                  style: TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 14,
                      color: pal.textPrimary),
                ),
                const SizedBox(height: 10),
                ...VoiceService.curatedVoices.map((v) {
                  final sel = voice.selectedVoiceId == v.id;
                  return Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    decoration: BoxDecoration(
                      color: sel ? pal.tealTint : pal.cardSubtle,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                          color: sel ? AppColors.pastelTeal : pal.border),
                    ),
                    child: Pressable(
                      onTap: () => voice.selectVoice(v.id),
                      borderRadius: BorderRadius.circular(14),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 11),
                        child: Row(
                          children: [
                            Icon(
                              sel
                                  ? Icons.radio_button_checked_rounded
                                  : Icons.radio_button_off_rounded,
                              size: 20,
                              color: sel
                                  ? AppColors.statusActive
                                  : pal.textTertiary,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(v.name,
                                      style: TextStyle(
                                          fontWeight: FontWeight.w700,
                                          color: pal.textPrimary)),
                                  Text(
                                    v.description,
                                    style: TextStyle(
                                      fontSize: 12,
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
                const SizedBox(height: 6),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: () {
                      if (voice.isSpeaking) {
                        voice.stopSpeaking();
                      } else {
                        final spoken = settings.spokenName;
                        final line = spoken.isNotEmpty
                            ? "Hello $spoken, I'm Iky. Ready whenever you are."
                            : "Hello, I'm Iky. Ready whenever you are.";
                        voice.speak(line, isPreview: true);
                      }
                    },
                    icon: Icon(voice.isSpeaking
                        ? Icons.stop_rounded
                        : Icons.play_arrow_rounded),
                    label: Text(
                      voice.isSpeaking ? 'Stop Preview' : 'Preview Voice',
                    ),
                  ),
                ),
                if (voice.unavailableMessage != null) ...[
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
                      voice.unavailableMessage!,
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

          const SizedBox(height: 22),

          // 3. APPEARANCE & TIME FORMAT
          _sectionTitle(pal, 'Appearance'),
          _card(
            pal,
            child: Column(
              children: [
                Row(
                  children: [
                    _themeOption(pal, settings, ThemeMode.light, 'Light',
                        Icons.light_mode_rounded),
                    const SizedBox(width: 8),
                    _themeOption(pal, settings, ThemeMode.dark, 'Dark',
                        Icons.dark_mode_rounded),
                    const SizedBox(width: 8),
                    _themeOption(pal, settings, ThemeMode.system, 'System',
                        Icons.brightness_auto_rounded),
                  ],
                ),
                Divider(color: pal.border, height: 22),
                Material(
                  color: Colors.transparent,
                  child: SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      '24-hour time',
                      style: TextStyle(
                          fontWeight: FontWeight.w600, color: pal.textPrimary),
                    ),
                    subtitle: Text(
                      settings.use24HourFormat
                          ? 'Using 24-hour clock (e.g. 14:30)'
                          : 'Using 12-hour clock with AM/PM (default)',
                      style: TextStyle(fontSize: 12.5, color: pal.textSecondary),
                    ),
                    value: settings.use24HourFormat,
                    onChanged: settings.setUse24HourFormat,
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 22),

          // 4. NOTIFICATIONS & REMINDERS
          _sectionTitle(pal, 'Notifications & Reminders'),
          _card(
            pal,
            child: Column(
              children: [
                _permLine(
                  pal,
                  'Notifications',
                  localNotif?.notificationsGranted ?? false,
                  () => localNotif
                      ?.requestSinglePermission(Permission.notification),
                ),
                _permLine(
                  pal,
                  'Exact Reminders',
                  localNotif?.exactAlarmsGranted ?? false,
                  () => localNotif
                      ?.requestSinglePermission(Permission.scheduleExactAlarm),
                ),
                _permLine(
                  pal,
                  'Microphone',
                  localNotif?.microphoneGranted ?? false,
                  () =>
                      localNotif?.requestSinglePermission(Permission.microphone),
                ),
                _permLine(
                  pal,
                  'Unrestricted Battery',
                  localNotif?.batteryOptIgnored ?? false,
                  () => localNotif?.requestSinglePermission(
                      Permission.ignoreBatteryOptimizations),
                ),
                if (!(localNotif?.batteryOptIgnored ?? true))
                  Padding(
                    padding: const EdgeInsets.only(top: 2, bottom: 4),
                    child: Text(
                      'Allow Unrestricted Battery so reminders still fire while the screen is locked.',
                      style: TextStyle(
                        fontSize: 12,
                        color: pal.textSecondary,
                      ),
                    ),
                  ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    onPressed: () async {
                      final ok =
                          await settings.scheduleOneMinuteSpokenReminder();
                      setState(() {
                        _statusFeedback = ok
                            ? 'Spoken reminder set for 1 minute from now.'
                            : 'Allow exact reminders above first.';
                      });
                    },
                    icon: const Icon(Icons.timer_outlined, size: 18),
                    label: const Text('Test 1-Min Spoken Reminder'),
                  ),
                ),
                if (_statusFeedback != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    _statusFeedback!,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: pal.textPrimary,
                    ),
                  ),
                ],
              ],
            ),
          ),

          const SizedBox(height: 22),

          // 5. CONNECTED ACCOUNTS
          _sectionTitle(pal, 'Connected Accounts'),
          _card(
            pal,
            child: Column(
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                          color: pal.yellowTint, shape: BoxShape.circle),
                      child: Icon(Icons.mail_outline_rounded,
                          color: pal.textPrimary),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Email',
                              style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color: pal.textPrimary)),
                          Text(
                            settings.emailConnected
                                ? (settings.emailAuthMode == 'Google'
                                    ? 'Connected via Google (${settings.emailAddress})'
                                    : 'Connected via app password (${settings.emailAddress})')
                                : 'Not connected',
                            style: TextStyle(
                                fontSize: 12.5,
                                color: settings.emailConnected
                                    ? AppColors.statusActive
                                    : pal.textSecondary),
                          ),
                        ],
                      ),
                    ),
                    if (settings.emailConnected) ...[
                      TextButton(
                        onPressed: () async {
                          await settings.disconnectEmail();
                        },
                        child: const Text('Disconnect',
                            style: TextStyle(color: AppColors.danger)),
                      ),
                      const SizedBox(width: 4),
                    ],
                    OutlinedButton(
                      onPressed: () => _showEmailLinkDialog(context, pal),
                      child: Text(
                          settings.emailConnected ? 'Reconnect' : 'Connect'),
                    ),
                  ],
                ),
                Divider(color: pal.border, height: 24),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                              color: pal.tealTint, shape: BoxShape.circle),
                          child: Icon(Icons.calendar_today_rounded,
                              color: pal.textPrimary),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Calendar',
                                  style: TextStyle(
                                      fontWeight: FontWeight.w700,
                                      color: pal.textPrimary)),
                              Text(
                                settings.calendarDeviceGranted
                                    ? 'Synced (${settings.syncedCalendarsCount} phone calendars)'
                                    : settings.googleCalendarConnected
                                        ? 'Connected via Google Calendar'
                                        : 'Permission needed',
                                style: TextStyle(
                                    fontSize: 12.5,
                                    color: settings.calendarConnected
                                        ? AppColors.statusActive
                                        : pal.textSecondary),
                              ),
                            ],
                          ),
                        ),
                        OutlinedButton(
                          onPressed: _calendarBusy
                              ? null
                              : () => _handleCalendarTap(settings),
                          child: _calendarBusy
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                      strokeWidth: 2),
                                )
                              : Text(
                                  settings.calendarDeviceGranted
                                      ? 'Refresh'
                                      : settings.calendarPermanentlyDenied
                                          ? 'Open Settings'
                                          : 'Allow',
                                ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton.icon(
                        onPressed: _googleCalendarBusy
                            ? null
                            : () => _handleGoogleCalendarTap(settings),
                        icon: _googleCalendarBusy
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2),
                              )
                            : Icon(
                                settings.googleCalendarConnected
                                    ? Icons.check_circle_rounded
                                    : Icons.g_mobiledata_rounded,
                                size: 20,
                                color: settings.googleCalendarConnected
                                    ? AppColors.statusActive
                                    : pal.textPrimary,
                              ),
                        label: Text(
                          settings.googleCalendarConnected
                              ? 'Google Calendar Connected'
                              : 'Use my Google Calendar',
                        ),
                      ),
                    ),
                    if (_calendarFeedback != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          _calendarFeedback!,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: settings.calendarConnected
                                ? AppColors.statusActive
                                : pal.textSecondary,
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),

          const SizedBox(height: 22),

          // 6. PRIVACY
          _sectionTitle(pal, 'Privacy'),
          _card(
            pal,
            child: Column(
              children: [
                Material(
                  color: Colors.transparent,
                  child: SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    secondary: const Icon(Icons.fingerprint_rounded),
                    title: Text(
                      'App Lock',
                      style: TextStyle(
                          fontWeight: FontWeight.w600, color: pal.textPrimary),
                    ),
                    subtitle: Text(
                      'Require fingerprint or device PIN on open and after 30s in background',
                      style: TextStyle(fontSize: 12.5, color: pal.textSecondary),
                    ),
                    value: settings.appLockEnabled,
                    onChanged: (v) async {
                      final ok = await settings.toggleAppLock(v);
                      if (!ok && context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                              content: Text(
                                  'Device biometric/PIN lock unavailable')),
                        );
                      }
                    },
                  ),
                ),
                Divider(color: pal.border, height: 18),
                Material(
                  color: Colors.transparent,
                  child: SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    secondary: const Icon(Icons.visibility_off_outlined),
                    title: Text(
                      'Hide content in recent apps',
                      style: TextStyle(
                          fontWeight: FontWeight.w600, color: pal.textPrimary),
                    ),
                    subtitle: Text(
                      settings.appLockEnabled
                          ? 'Always active while App Lock is enabled'
                          : 'Blank screen preview in Android recent apps switcher',
                      style: TextStyle(fontSize: 12.5, color: pal.textSecondary),
                    ),
                    value: settings.hideRecentsPreview,
                    onChanged: settings.appLockEnabled
                        ? null
                        : (v) => settings.toggleHideRecentsPreview(v),
                  ),
                ),
                Divider(color: pal.border, height: 18),
                Material(
                  color: Colors.transparent,
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.shield_outlined, color: pal.textPrimary),
                    title: Text(
                      'What Iky shares',
                      style: TextStyle(
                          fontWeight: FontWeight.w600, color: pal.textPrimary),
                    ),
                    subtitle: Text(
                      'See what leaves your phone and what stays private',
                      style: TextStyle(fontSize: 12.5, color: pal.textSecondary),
                    ),
                    trailing: Icon(Icons.chevron_right_rounded,
                        color: pal.textSecondary),
                    onTap: () => _showWhatIkySharesSheet(context, pal),
                  ),
                ),
                Divider(color: pal.border, height: 18),
                Material(
                  color: Colors.transparent,
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.delete_sweep_outlined,
                        color: AppColors.danger),
                    title: const Text(
                      'Clear Chat History',
                      style: TextStyle(
                          fontWeight: FontWeight.w600, color: AppColors.danger),
                    ),
                    onTap: () async {
                      final confirmed = await showDialog<bool>(
                        context: context,
                        builder: (dCtx) => AlertDialog(
                          title: const Text('Clear all conversations?'),
                          content: const Text(
                              'This removes your saved chat threads on this phone.'),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(dCtx, false),
                              child: const Text('Cancel'),
                            ),
                            TextButton(
                              onPressed: () => Navigator.pop(dCtx, true),
                              child: const Text('Clear',
                                  style: TextStyle(color: AppColors.danger)),
                            ),
                          ],
                        ),
                      );
                      if (confirmed == true) {
                        await chat.clearAllChats();
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                                content: Text('Chat history cleared')),
                          );
                        }
                      }
                    },
                  ),
                ),
                Divider(color: pal.border, height: 18),
                Material(
                  color: Colors.transparent,
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.delete_forever_outlined,
                        color: AppColors.danger),
                    title: const Text(
                      'Delete all my data',
                      style: TextStyle(
                          fontWeight: FontWeight.w600, color: AppColors.danger),
                    ),
                    subtitle: Text(
                      'Erase tasks, chats, cached audio, accounts & start fresh',
                      style: TextStyle(fontSize: 12.5, color: pal.textSecondary),
                    ),
                    onTap: () async {
                      final tasks = context.read<TaskProvider>();
                      final confirmed = await showDialog<bool>(
                        context: context,
                        builder: (dCtx) => AlertDialog(
                          title: const Text('Delete all my data?'),
                          content: const Text(
                              'This permanently deletes your encrypted database, saved accounts, cached voice files, alarms, and settings on this phone.'),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(dCtx, false),
                              child: const Text('Cancel'),
                            ),
                            TextButton(
                              onPressed: () => Navigator.pop(dCtx, true),
                              child: const Text('Delete Everything',
                                  style: TextStyle(color: AppColors.danger)),
                            ),
                          ],
                        ),
                      );
                      if (confirmed == true) {
                        await settings.deleteAllUserData(
                          onAfterReset: () {
                            chat.resetAfterDataWipe();
                            tasks.loadTasks();
                          },
                        );
                      }
                    },
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 22),

          // 7. ABOUT
          _sectionTitle(pal, 'About'),
          _card(
            pal,
            child: Column(
              children: [
                Row(
                  children: [
                    const IkyLogo(size: 48),
                    const SizedBox(width: 14),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Iky',
                            style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                                color: pal.textPrimary)),
                        GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () {
                            _versionTapCount++;
                            if (_versionTapCount >= 7) {
                              _versionTapCount = 0;
                              _showDiagnosticLogSheet(context, pal);
                            }
                          },
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            child: Text(
                                'Version ${updater?.currentVersion ?? '2.0.5'}',
                                style: TextStyle(
                                    fontSize: 13, color: pal.textSecondary)),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                if (updater != null) ...[
                  const SizedBox(height: 14),
                  Divider(color: pal.border, height: 1),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'App Updates',
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                color: pal.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Download the newest IkyBot APK there, then tap it to install.',
                              style: TextStyle(
                                fontSize: 12.5,
                                color: pal.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      OutlinedButton(
                        onPressed: () async {
                          final ok = await updater.openReleasesPage();
                          if (!ok && context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text(
                                  "Couldn't open your browser right now.",
                                ),
                              ),
                            );
                          }
                        },
                        child: const Text('Check for updates'),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton(
                    onPressed: settings.replayOnboarding,
                    child: const Text('Replay Welcome Guide'),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 28),
        ],
      ),
    );
  }

  void _showWhatIkySharesSheet(BuildContext context, IkyPalette pal) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: pal.bg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(22, 22, 22, 26),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'What Iky shares',
                style: TextStyle(
                  fontSize: 21,
                  fontWeight: FontWeight.w700,
                  color: pal.textPrimary,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Iky keeps your personal data on this phone whenever possible.',
                style: TextStyle(fontSize: 13.5, color: pal.textSecondary),
              ),
              const SizedBox(height: 16),
              _privacyInfoRow(
                pal,
                Icons.chat_bubble_outline_rounded,
                'Chat messages',
                'Message text goes to Google Gemini for answers and assistant actions.',
              ),
              const SizedBox(height: 12),
              _privacyInfoRow(
                pal,
                Icons.record_voice_over_outlined,
                'Voice replies',
                'Only the text of replies goes to ElevenLabs to generate spoken audio.',
              ),
              const SizedBox(height: 12),
              _privacyInfoRow(
                pal,
                Icons.mail_outline_rounded,
                'Email & calendar content',
                'Email and calendar content is read on the phone and only sent to Gemini when you ask about it.',
              ),
              const SizedBox(height: 12),
              _privacyInfoRow(
                pal,
                Icons.lock_outline_rounded,
                'Everything else stays on your phone',
                'Nothing else leaves the phone — no analytics, no tracking, and no ads.',
              ),
              const SizedBox(height: 18),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Got it'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _privacyInfoRow(
    IkyPalette pal,
    IconData icon,
    String title,
    String body,
  ) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: pal.card,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: pal.border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 22, color: pal.textPrimary),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: pal.textPrimary,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  body,
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.35,
                    color: pal.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _sectionTitle(IkyPalette pal, String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10, left: 4),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 16.5,
          fontWeight: FontWeight.w700,
          color: pal.textPrimary,
        ),
      ),
    );
  }

  Widget _card(IkyPalette pal, {required Widget child}) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: pal.card,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: pal.border),
      ),
      child: child,
    );
  }

  Widget _themeOption(
    IkyPalette pal,
    SettingsProvider settings,
    ThemeMode mode,
    String label,
    IconData icon,
  ) {
    final active = settings.themeMode == mode;
    return Expanded(
      child: Pressable(
        onTap: () => settings.setThemeMode(mode),
        borderRadius: BorderRadius.circular(16),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(vertical: 12),
          decoration: BoxDecoration(
            color: active ? pal.pillBg : pal.cardSubtle,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(
            children: [
              Icon(icon,
                  size: 19, color: active ? pal.pillFg : pal.textPrimary),
              const SizedBox(height: 4),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: active ? pal.pillFg : pal.textPrimary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _permLine(
    IkyPalette pal,
    String label,
    bool granted,
    VoidCallback onFix,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Icon(
            granted ? Icons.check_circle_rounded : Icons.error_outline_rounded,
            size: 19,
            color: granted ? AppColors.statusActive : AppColors.statusPaused,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                  fontWeight: FontWeight.w600, color: pal.textPrimary),
            ),
          ),
          if (!granted)
            TextButton(
              onPressed: onFix,
              child: const Text('Fix'),
            )
          else
            const Text(
              'Ready',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: AppColors.statusActive,
              ),
            ),
        ],
      ),
    );
  }
}
