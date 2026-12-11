import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';
import '../providers/chat_provider.dart';
import '../providers/settings_provider.dart';
import '../providers/task_provider.dart';
import '../services/app_updater_service.dart';
import '../services/calendar_service.dart';
import '../services/diagnostic_log_service.dart';
import '../services/local_db_service.dart';
import '../services/local_notification_service.dart';
import '../services/secret_store_service.dart';
import '../services/voice_service.dart';
import '../theme/app_colors.dart';
import 'memory_screen.dart';
import '../utils/time_formatter.dart';
import '../widgets/api_key_setup_cards.dart';
import '../widgets/email_setup_card.dart';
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
  bool _calendarFeedbackIsError = false;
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
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text(
                          'Pronunciation (optional)',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: pal.textPrimary,
                          ),
                        ),
                      ),
                      TextButton.icon(
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                        ),
                        onPressed: spokenPreview.isEmpty
                            ? null
                            : () => voice.speak(
                                  "Hello $spokenPreview, I'm Iky.",
                                  isPreview: true,
                                ),
                        icon: const Icon(Icons.volume_up_outlined, size: 18),
                        label: const Text('Hear it'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  TextField(
                    controller: pronCtrl,
                    maxLength: 36,
                    onChanged: (_) => setModal(() {}),
                    decoration: const InputDecoration(
                      hintText: 'e.g. Sah-koo-tah',
                      prefixIcon: Icon(Icons.record_voice_over_outlined),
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
                                  await settings.setProfileName(
                                    name: nameCtrl.text.trim(),
                                    pronunciation: pronCtrl.text,
                                  );
                                  final savedDisplay = settings.userName;
                                  if (ctx.mounted) Navigator.pop(ctx);
                                  if (mounted) {
                                    ScaffoldMessenger.of(this.context)
                                        .showSnackBar(
                                      SnackBar(
                                        content: Text(
                                            "Done - I'll call you $savedDisplay"),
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
        _calendarFeedbackIsError = false;
        _calendarFeedback =
            'Calendar synced (${settings.syncedCalendarsCount} calendars)';
      });
    } else if (res == CalendarPermResult.permanentlyDenied) {
      setState(() {
        _calendarFeedbackIsError = true;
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
        _calendarFeedbackIsError = true;
        _calendarFeedback = 'Calendar access denied — tap Allow again anytime';
      });
    }
  }

  Future<void> _handleGoogleCalendarTap(SettingsProvider settings) async {
    if (_googleCalendarBusy) return;
    setState(() {
      _googleCalendarBusy = true;
      _calendarFeedback = null;
      _calendarFeedbackIsError = false;
    });
    final res = await settings.enableGoogleCalendarRest();
    if (!mounted) return;
    setState(() {
      _googleCalendarBusy = false;
      _calendarFeedbackIsError = !res.ok;
      _calendarFeedback = res.message;
    });
  }

  void _showWritableCalendarPicker(
    BuildContext context,
    IkyPalette pal,
    SettingsProvider settings,
  ) {
    final writable = settings.writableCalendars;
    final currentId = settings.selectedWritableCalendar?.id;
    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      backgroundColor: pal.bg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(22, 20, 22, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Save new events to',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w700,
                color: pal.textPrimary,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Only writable calendars on this phone are shown. Holiday and read-only feeds are hidden.',
              style: TextStyle(fontSize: 13, color: pal.textSecondary),
            ),
            const SizedBox(height: 14),
            if (writable.isEmpty)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: pal.yellowTint,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: pal.border),
                ),
                child: Text(
                  'No writable calendar found yet. Sign in to Google Calendar or create a local calendar in your Calendar app, then tap Refresh.',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: pal.textPrimary,
                  ),
                ),
              )
            else
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: writable.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (_, idx) {
                    final cal = writable[idx];
                    final selected = cal.id == currentId;
                    return Material(
                      color: selected ? pal.tealTint : pal.card,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                        side: BorderSide(
                          color: selected ? AppColors.pastelTeal : pal.border,
                        ),
                      ),
                      child: ListTile(
                        leading: Icon(
                          selected
                              ? Icons.radio_button_checked_rounded
                              : Icons.radio_button_off_rounded,
                          color: selected
                              ? AppColors.statusActive
                              : pal.textTertiary,
                        ),
                        title: Text(
                          cal.name,
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: pal.textPrimary,
                          ),
                        ),
                        subtitle: cal.accountName.isNotEmpty
                            ? Text(
                                cal.accountName,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: pal.textSecondary,
                                ),
                              )
                            : null,
                        onTap: () async {
                          await settings.setSelectedWritableCalendarId(cal.id);
                          if (ctx.mounted) Navigator.pop(ctx);
                        },
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }

  void _showAiKeyDialog(BuildContext context, IkyPalette pal) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: pal.bg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(
          22,
          20,
          22,
          20 + MediaQuery.of(ctx).viewInsets.bottom,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Google Gemini Key',
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      color: pal.textPrimary,
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(ctx),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                'Stored encrypted on this phone. Requests go directly to Google.',
                style: TextStyle(fontSize: 13.5, color: pal.textSecondary),
              ),
              const SizedBox(height: 14),
              AiKeySetupCard(
                onVerified: () async {
                  await Future.delayed(const Duration(milliseconds: 500));
                  if (ctx.mounted) Navigator.pop(ctx);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showVoiceKeyDialog(BuildContext context, IkyPalette pal) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: pal.bg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(
          22,
          20,
          22,
          20 + MediaQuery.of(ctx).viewInsets.bottom,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'ElevenLabs Voice Key',
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      color: pal.textPrimary,
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(ctx),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                'Optional. Add your free ElevenLabs key with Text to Speech permission to unlock spoken replies.',
                style: TextStyle(fontSize: 13.5, color: pal.textSecondary),
              ),
              const SizedBox(height: 14),
              VoiceKeySetupCard(
                onVerified: () async {
                  await Future.delayed(const Duration(milliseconds: 500));
                  if (ctx.mounted) Navigator.pop(ctx);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showEmailLinkDialog(BuildContext context, IkyPalette pal) {
    final settings = context.read<SettingsProvider>();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: pal.bg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(
          22,
          20,
          22,
          20 + MediaQuery.of(ctx).viewInsets.bottom,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Connect Email',
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      color: pal.textPrimary,
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(ctx),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                'Let Iky summarize unread mail and send replies when you confirm.',
                style: TextStyle(fontSize: 13.5, color: pal.textSecondary),
              ),
              const SizedBox(height: 14),
              EmailSetupCard(
                onVerified: () async {
                  await Future.delayed(const Duration(milliseconds: 500));
                  if (ctx.mounted) Navigator.pop(ctx);
                },
              ),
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
    );
  }

  @override
  Widget build(BuildContext context) {
    final pal = IkyPalette.of(context);
    final voice = context.watch<VoiceService>();
    final settings = context.watch<SettingsProvider>();
    final localNotif = context.watch<LocalNotificationService?>();
    final updater = context.watch<AppUpdaterService?>();
    final secrets = context.watch<SecretStoreService?>();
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
                const SizedBox(height: 10),
                Material(
                  color: pal.cardSubtle,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16)),
                  child: ListTile(
                    leading: const Icon(Icons.notifications_none_rounded),
                    title: const Text('Default To-do Reminder',
                        style: TextStyle(fontWeight: FontWeight.w600)),
                    trailing: Text(
                      TimeFormatter.formatTimeOfDay(
                        settings.defaultTodoReminderTime,
                        use24Hour: settings.use24HourFormat,
                      ),
                      style: const TextStyle(
                          fontWeight: FontWeight.w700, fontSize: 15),
                    ),
                    onTap: () async {
                      final picked = await showTimePicker(
                        context: context,
                        initialTime: settings.defaultTodoReminderTime,
                        builder: (pCtx, child) => MediaQuery(
                          data: MediaQuery.of(pCtx).copyWith(
                            alwaysUse24HourFormat: settings.use24HourFormat,
                          ),
                          child: child ?? const SizedBox.shrink(),
                        ),
                      );
                      if (picked != null) {
                        await settings.setDefaultTodoReminderTime(picked);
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
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      "Choose Iky's Voice",
                      style: TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 14,
                          color: pal.textPrimary),
                    ),
                    if (!voice.hasVoiceKey) const NeedsKeyChip(),
                  ],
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
                      onTap: () async {
                        await voice.selectVoice(v.id);
                        if (!voice.hasVoiceKey && context.mounted) {
                          await showVoiceKeySetupSheet(
                            context,
                            spokenName: settings.spokenName,
                          );
                        }
                      },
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
                    onPressed: () async {
                      if (!voice.hasVoiceKey) {
                        await showVoiceKeySetupSheet(
                          context,
                          spokenName: settings.spokenName,
                        );
                        return;
                      }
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

          // 5. CONNECTIONS
          _sectionTitle(pal, 'Connections'),
          _card(
            pal,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // AI (Gemini)
                _buildConnectionRow(
                  pal: pal,
                  icon: Icons.auto_awesome_rounded,
                  iconBg: pal.purpleTint,
                  title: 'AI (Gemini)',
                  status: (secrets?.hasGemini ?? false)
                      ? 'Connected'
                      : 'Not connected',
                  isConnected: secrets?.hasGemini ?? false,
                  detailLine: (secrets?.hasGemini ?? false)
                      ? ((secrets?.hasProxy ?? false)
                          ? 'Managed proxy'
                          : 'Key: ${secrets!.maskedGeminiKey}')
                      : null,
                  primaryAction: OutlinedButton(
                    onPressed: () => _showAiKeyDialog(context, pal),
                    child: Text((secrets?.hasGemini ?? false)
                        ? 'Change key'
                        : 'Add key'),
                  ),
                  destructiveMenuLabel:
                      ((secrets?.hasGemini ?? false) &&
                              !(secrets?.hasProxy ?? false))
                          ? 'Remove key'
                          : null,
                  onDestructiveSelected: () => _confirmRemoveGeminiKey(
                    context,
                    secrets,
                  ),
                ),
                Divider(color: pal.border, height: 24),
                // Voice (ElevenLabs)
                _buildConnectionRow(
                  pal: pal,
                  icon: Icons.record_voice_over_rounded,
                  iconBg: pal.tealTint,
                  title: 'Voice (ElevenLabs)',
                  status: voice.hasVoiceKey
                      ? 'Connected'
                      : 'Not connected (text-only mode)',
                  isConnected: voice.hasVoiceKey,
                  detailLine: voice.hasVoiceKey
                      ? ((secrets?.hasProxy ?? false)
                          ? 'Managed proxy'
                          : 'Key: ${secrets?.maskedElevenLabsKey ?? 'saved'}')
                      : null,
                  primaryAction: OutlinedButton(
                    onPressed: () => _showVoiceKeyDialog(context, pal),
                    child: Text(voice.hasVoiceKey ? 'Change key' : 'Add key'),
                  ),
                  destructiveMenuLabel:
                      (voice.hasVoiceKey && !(secrets?.hasProxy ?? false))
                          ? 'Remove key'
                          : null,
                  onDestructiveSelected: () => _confirmRemoveVoiceKey(
                    context,
                    secrets,
                    voice,
                  ),
                ),
                Divider(color: pal.border, height: 24),
                // Email
                _buildConnectionRow(
                  pal: pal,
                  icon: Icons.mail_outline_rounded,
                  iconBg: pal.yellowTint,
                  title: 'Email',
                  status: settings.emailConnected
                      ? (settings.emailAuthMode == 'Google' ||
                              settings.emailAuthMode == 'Google Sign-In'
                          ? 'Connected via Google'
                          : 'Connected via app password')
                      : 'Not connected',
                  isConnected: settings.emailConnected,
                  detailLine: settings.emailConnected &&
                          settings.emailAddress.isNotEmpty
                      ? settings.emailAddress
                      : null,
                  primaryAction: OutlinedButton(
                    onPressed: () => _showEmailLinkDialog(context, pal),
                    child: Text(
                        settings.emailConnected ? 'Reconnect' : 'Connect'),
                  ),
                  destructiveMenuLabel:
                      settings.emailConnected ? 'Disconnect' : null,
                  onDestructiveSelected: () => _confirmDisconnectEmail(
                    context,
                    settings,
                  ),
                ),
                Divider(color: pal.border, height: 24),
                // Calendar
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildConnectionRow(
                      pal: pal,
                      icon: Icons.calendar_today_rounded,
                      iconBg: pal.tealTint,
                      title: 'Calendar',
                      status: settings.calendarDeviceGranted
                          ? 'Synced'
                          : settings.googleCalendarConnected
                              ? 'Connected via Google Calendar'
                              : 'Permission needed',
                      isConnected: settings.calendarConnected,
                      detailLine: settings.calendarDeviceGranted
                          ? '${settings.syncedCalendarsCount} phone calendars'
                          : null,
                      primaryAction: OutlinedButton(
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
                    ),
                    if (settings.calendarDeviceGranted) ...[
                      const SizedBox(height: 10),
                      Material(
                        color: pal.cardSubtle,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                          side: BorderSide(color: pal.border),
                        ),
                        child: ListTile(
                          dense: true,
                          title: Text(
                            'Save new events to',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: pal.textPrimary,
                            ),
                          ),
                          subtitle: Text(
                            settings.selectedWritableCalendar != null
                                ? settings.selectedWritableCalendar!.displayLabel
                                : 'No writable calendar found — open your Calendar app to add one',
                            style: TextStyle(
                              fontSize: 12,
                              color: settings.selectedWritableCalendar != null
                                  ? pal.textSecondary
                                  : AppColors.statusPaused,
                            ),
                          ),
                          trailing: Icon(
                            Icons.chevron_right_rounded,
                            color: pal.textSecondary,
                          ),
                          onTap: () => _showWritableCalendarPicker(
                            context,
                            pal,
                            settings,
                          ),
                        ),
                      ),
                    ],
                    if (settings.hasGoogleClientId) ...[
                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Padding(
                          padding: const EdgeInsets.only(left: 52),
                          child: TextButton.icon(
                            onPressed: _googleCalendarBusy
                                ? null
                                : () => _handleGoogleCalendarTap(settings),
                            icon: _googleCalendarBusy
                                ? const SizedBox(
                                    width: 14,
                                    height: 14,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 2),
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
                      ),
                    ],
                    if (_calendarFeedback != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(
                          _calendarFeedback!,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: _calendarFeedbackIsError
                                ? AppColors.danger
                                : (settings.calendarConnected
                                    ? AppColors.statusActive
                                    : pal.textSecondary),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),

          const SizedBox(height: 22),

          // 6. MEMORY
          _sectionTitle(pal, 'Memory'),
          _card(
            pal,
            child: Column(
              children: [
                Material(
                  color: Colors.transparent,
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.psychology_alt_outlined,
                        color: pal.textPrimary),
                    title: Text(
                      'What Iky remembers',
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: pal.textPrimary,
                      ),
                    ),
                    subtitle: Text(
                      'View, pin, edit, or delete saved facts',
                      style: TextStyle(fontSize: 12.5, color: pal.textSecondary),
                    ),
                    trailing: Icon(Icons.chevron_right_rounded,
                        color: pal.textSecondary),
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const MemoryScreen()),
                    ),
                  ),
                ),
                Divider(color: pal.border, height: 18),
                Material(
                  color: Colors.transparent,
                  child: SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      'Learn from my chats',
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: pal.textPrimary,
                      ),
                    ),
                    subtitle: Text(
                      'Saves helpful preferences and routines automatically',
                      style: TextStyle(fontSize: 12.5, color: pal.textSecondary),
                    ),
                    value: settings.learnFromChats,
                    onChanged: settings.setLearnFromChats,
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 22),

          // 7. PRIVACY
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
                            'Your messages will be deleted. Iky will still remember your saved facts (manage in Settings -> Memory).',
                          ),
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
                                'Version ${updater?.currentVersion ?? '2.0.6'}',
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
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'App Updates',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: pal.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        updater.statusMessage,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: (updater.hasAvailableUpdate ||
                                  updater.status ==
                                      UpdateCheckStatus.upToDate)
                              ? FontWeight.w600
                              : FontWeight.w400,
                          color: updater.hasAvailableUpdate ||
                                  updater.status ==
                                      UpdateCheckStatus.upToDate
                              ? AppColors.statusActive
                              : updater.status ==
                                          UpdateCheckStatus.offline ||
                                      updater.status ==
                                          UpdateCheckStatus.rateLimited
                                  ? AppColors.danger
                                  : pal.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 10),
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton(
                          onPressed:
                              updater.status == UpdateCheckStatus.checking
                                  ? null
                                  : () => updater.checkForUpdates(
                                        forceRefresh: true,
                                      ),
                          child: updater.status == UpdateCheckStatus.checking
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                      strokeWidth: 2),
                                )
                              : const Text('Check for updates'),
                        ),
                      ),
                    ],
                  ),
                  if (updater.hasAvailableUpdate &&
                      updater.latestRelease != null) ...[
                    if (updater.latestRelease!.releaseNotes.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(11),
                        decoration: BoxDecoration(
                          color: pal.cardSubtle,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: pal.border),
                        ),
                        child: Text(
                          updater.latestRelease!.releaseNotes,
                          style: TextStyle(
                            fontSize: 12.5,
                            color: pal.textSecondary,
                            height: 1.4,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton(
                        onPressed: updater.downloadUpdate,
                        child: const Text('Download update'),
                      ),
                    ),
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton(
                        onPressed: updater.openReleaseNotes,
                        child: const Text('View release notes'),
                      ),
                    ),
                    if (updater.checksumAsset != null) ...[
                      const SizedBox(height: 6),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          onPressed: () async {
                            final sum = await updater.fetchChecksumText();
                            if (sum != null && sum.isNotEmpty) {
                              await Clipboard.setData(
                                ClipboardData(text: sum),
                              );
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                      content: Text('Checksum copied')),
                                );
                              }
                            }
                          },
                          icon: const Icon(Icons.copy_rounded, size: 15),
                          label: const Text('Copy checksum'),
                        ),
                      ),
                    ],
                  ],
                  if (updater.downloadHint != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      updater.downloadHint!,
                      style: TextStyle(
                        fontSize: 12,
                        color: pal.textSecondary,
                        height: 1.35,
                      ),
                    ),
                  ],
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
                'Messages go to Google Gemini using your own API key for answers and assistant actions.',
              ),
              const SizedBox(height: 12),
              _privacyInfoRow(
                pal,
                Icons.record_voice_over_outlined,
                'Voice replies',
                'Reply text goes to ElevenLabs only if you add an optional voice key.',
              ),
              const SizedBox(height: 12),
              _privacyInfoRow(
                pal,
                Icons.mail_outline_rounded,
                'Email & calendar content',
                'Email and calendar content is read on your phone and sent to Gemini only when you ask about it.',
              ),
              const SizedBox(height: 12),
              _privacyInfoRow(
                pal,
                Icons.psychology_alt_outlined,
                'Long-term memory',
                'Memory stays encrypted on your phone. Short relevant snippets of it are sent to Gemini with your question so Iky can answer personally.',
              ),
              const SizedBox(height: 12),
              _privacyInfoRow(
                pal,
                Icons.lock_outline_rounded,
                'Everything else stays on your phone',
                'No analytics, no ads, and no Iky server — everything stays encrypted on your phone.',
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

  Widget _buildConnectionRow({
    required IkyPalette pal,
    required IconData icon,
    required Color iconBg,
    required String title,
    required String status,
    required bool isConnected,
    String? detailLine,
    required Widget primaryAction,
    String? destructiveMenuLabel,
    VoidCallback? onDestructiveSelected,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: iconBg, shape: BoxShape.circle),
              child: Icon(icon, color: pal.textPrimary),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 15,
                      color: pal.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    status,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: isConnected
                          ? AppColors.statusActive
                          : pal.textSecondary,
                    ),
                  ),
                  if (detailLine != null && detailLine.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      detailLine,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: pal.textSecondary,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Padding(
          padding: const EdgeInsets.only(left: 56),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              primaryAction,
              if (destructiveMenuLabel != null &&
                  onDestructiveSelected != null)
                PopupMenuButton<String>(
                  tooltip: 'More options for $title',
                  icon: Icon(
                    Icons.more_vert_rounded,
                    color: pal.textSecondary,
                  ),
                  onSelected: (value) {
                    if (value == 'destructive') {
                      onDestructiveSelected();
                    }
                  },
                  itemBuilder: (_) => [
                    PopupMenuItem<String>(
                      value: 'destructive',
                      child: Text(
                        destructiveMenuLabel,
                        style: const TextStyle(
                          color: AppColors.danger,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _confirmRemoveGeminiKey(
    BuildContext context,
    SecretStoreService? secrets,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dCtx) => AlertDialog(
        title: const Text('Remove your Gemini key?'),
        content: const Text(
          "Remove your Gemini key? Iky won't be able to answer until you add one.",
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dCtx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dCtx, true),
            child: const Text(
              'Remove',
              style: TextStyle(color: AppColors.danger),
            ),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await secrets?.removeGeminiApiKey(reason: 'user_confirmed_in_settings');
    }
  }

  Future<void> _confirmRemoveVoiceKey(
    BuildContext context,
    SecretStoreService? secrets,
    VoiceService voice,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dCtx) => AlertDialog(
        title: const Text('Remove your voice key?'),
        content: const Text(
          'Remove your voice key? Iky will switch back to text-only replies until you add one.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dCtx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dCtx, true),
            child: const Text(
              'Remove',
              style: TextStyle(color: AppColors.danger),
            ),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await secrets?.removeElevenLabsApiKey(
        reason: 'user_confirmed_in_settings',
      );
      voice.refreshVoiceKeyState();
    }
  }

  Future<void> _confirmDisconnectEmail(
    BuildContext context,
    SettingsProvider settings,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dCtx) => AlertDialog(
        title: const Text('Disconnect email?'),
        content: const Text(
          "Iky won't be able to check or send emails until you reconnect.",
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dCtx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dCtx, true),
            child: const Text(
              'Disconnect',
              style: TextStyle(color: AppColors.danger),
            ),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await settings.disconnectEmail();
    }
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
