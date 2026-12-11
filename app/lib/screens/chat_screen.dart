import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/chat_provider.dart';
import '../providers/settings_provider.dart';
import '../providers/task_provider.dart';
import '../services/calendar_service.dart';
import '../services/voice_service.dart';
import '../theme/app_colors.dart';
import '../widgets/api_key_setup_cards.dart';
import '../widgets/chat_bubble.dart';
import '../widgets/email_setup_card.dart';
import '../widgets/iky_logo.dart';
import '../widgets/pressable.dart';
import '../widgets/typing_dots.dart';
import '../widgets/voice_orb_widget.dart';
import 'chat_history_screen.dart';

class ChatScreen extends StatefulWidget {
  final Function(int tabIndex, {bool openCreateTask})? onNavigateTab;

  const ChatScreen({super.key, this.onNavigateTab});

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final TextEditingController _textController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  int _lastMsgCount = 0;
  String _lastTailText = '';

  @override
  void dispose() {
    _textController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _openAiSetupSheet(BuildContext context) async {
    final pal = IkyPalette.of(context);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: pal.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(
          20,
          18,
          20,
          MediaQuery.of(ctx).viewInsets.bottom + 24,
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
                    'Connect your AI',
                    style: TextStyle(
                      fontSize: 20,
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
              const SizedBox(height: 8),
              AiKeySetupCard(
                onVerified: () => Navigator.pop(ctx),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openEmailSetupSheet(BuildContext context) async {
    final pal = IkyPalette.of(context);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: pal.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(
          20,
          18,
          20,
          MediaQuery.of(ctx).viewInsets.bottom + 24,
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
                      fontSize: 20,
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
              const SizedBox(height: 8),
              EmailSetupCard(
                onVerified: () => Navigator.pop(ctx),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _handleCalendarPermissionAction(BuildContext context) async {
    final settings = context.read<SettingsProvider>();
    final res = await settings.requestCalendarAccessWithStatus();
    if (!context.mounted) return;
    if (res == CalendarPermResult.granted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Calendar access granted — try again now!')),
      );
    } else if (res == CalendarPermResult.permanentlyDenied) {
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
    }
  }

  void _sendPrompt([String? overrideText]) {
    final text = overrideText ?? _textController.text;
    if (text.trim().isEmpty) return;
    context.read<ChatProvider>().sendMessage(text);
    if (overrideText == null) {
      _textController.clear();
    }
  }

  @override
  Widget build(BuildContext context) {
    final pal = IkyPalette.of(context);
    final chatProvider = context.watch<ChatProvider>();
    final voiceService = context.watch<VoiceService>();

    final tailText = chatProvider.messages.isEmpty
        ? ''
        : chatProvider.messages.last.text;
    if (chatProvider.messages.length != _lastMsgCount ||
        tailText != _lastTailText) {
      _lastMsgCount = chatProvider.messages.length;
      _lastTailText = tailText;
      _scrollToBottom();
    }

    return Scaffold(
      backgroundColor: pal.bg,
      appBar: AppBar(
        title: Row(
          children: [
            const IkyLogo(size: 36),
            const SizedBox(width: 12),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Iky',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: pal.textPrimary,
                  ),
                ),
                Row(
                  children: [
                    Container(
                      width: 7,
                      height: 7,
                      decoration: const BoxDecoration(
                        color: AppColors.statusActive,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 5),
                    const Text(
                      'Online',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: AppColors.statusActive,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: Icon(Icons.history_rounded, color: pal.textPrimary),
            tooltip: 'Chat history',
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const ChatHistoryScreen()),
              );
            },
          ),
          IconButton(
            icon: Icon(Icons.add_comment_outlined, color: pal.textPrimary),
            tooltip: 'New chat',
            onPressed: () => chatProvider.startNewChat(),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: chatProvider.isInitializing
                ? const Center(child: CircularProgressIndicator())
                : ListView.builder(
                    controller: _scrollController,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 12),
                    itemCount: chatProvider.messages.length +
                        (chatProvider.isLoading ? 1 : 0),
                    itemBuilder: (context, index) {
                      if (index >= chatProvider.messages.length) {
                        return const TypingDots();
                      }
                      final message = chatProvider.messages[index];
                      return ChatBubble(
                        message: message,
                        onConfirmAction: (actionId, confirm) {
                          chatProvider.resolveConfirmation(
                              message.id, actionId, confirm);
                        },
                        onActionLink: (actionType, msg) async {
                          if (actionType == 'open_email_setup') {
                            _openEmailSetupSheet(context);
                          } else if (actionType == 'open_ai_setup') {
                            _openAiSetupSheet(context);
                          } else if (actionType == 'open_calendar') {
                            final rawMs = msg.actionPayload?['start_ms'];
                            final ms = rawMs is num ? rawMs.toInt() : null;
                            await chatProvider.openCalendarApp(startMs: ms);
                          } else if (actionType == 'undo_calendar_event') {
                            final res =
                                await chatProvider.undoCalendarEvent(msg.id);
                            if (context.mounted && res['ok'] != true) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    (res['reason'] ?? 'Could not undo event.')
                                        .toString(),
                                  ),
                                ),
                              );
                            }
                          } else if (actionType == 'open_tasks') {
                            context.read<TaskProvider>().setSegment('todo');
                            widget.onNavigateTab?.call(2);
                          } else if (actionType == 'undo_todo') {
                            final res = await chatProvider.undoCreatedTodo(msg.id);
                            if (context.mounted && res['ok'] != true) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    (res['reason'] ?? 'Could not undo to-do.')
                                        .toString(),
                                  ),
                                ),
                              );
                            }
                          } else if (actionType == 'open_calendar_permission' ||
                              actionType == 'open_app_settings') {
                            await _handleCalendarPermissionAction(context);
                          }
                        },
                        onSpeak: () {
                          if (voiceService.isSpeaking) {
                            voiceService.stopSpeaking();
                          } else {
                            voiceService.speak(message.text);
                          }
                        },
                      );
                    },
                  ),
          ),

          // Suggestion pills under greeting
          if (chatProvider.messages.length <= 2 &&
              !chatProvider.isLoading &&
              !chatProvider.isStreaming)
            SizedBox(
              height: 44,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                children: [
                  _suggestionChip(pal, 'What are my tasks?'),
                  _suggestionChip(pal, "Today's schedule"),
                  _suggestionChip(
                      pal, 'Remind me every weekday at 7 to revise DBMS'),
                  _suggestionChip(pal, 'Check unread emails'),
                ],
              ),
            ),

          // Slim speaking/listening pill placed cleanly above the composer (never covers content)
          if (voiceService.isSpeaking || voiceService.isListening)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: pal.card,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: (voiceService.isListening
                            ? AppColors.danger
                            : AppColors.pastelTeal)
                        .withValues(alpha: 0.6),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    VoiceOrbWidget(
                      isListening: voiceService.isListening,
                      isSpeaking: voiceService.isSpeaking,
                      size: 20,
                      showLabel: false,
                      showIdleOrb: true,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      voiceService.isListening
                          ? 'Listening...'
                          : 'Iky is speaking...',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: pal.textPrimary,
                      ),
                    ),
                    const SizedBox(width: 10),
                    GestureDetector(
                      onTap: () {
                        if (voiceService.isSpeaking) {
                          voiceService.stopSpeaking();
                        }
                        if (voiceService.isListening) {
                          voiceService.stopListening();
                        }
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: pal.pillBg,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Text(
                          'Stop',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: pal.pillFg,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),

          // Composer bar
          AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            decoration: BoxDecoration(
              color: pal.bg,
              border: Border(top: BorderSide(color: pal.border)),
            ),
            child: SafeArea(
              child: Row(
                children: [
                  Pressable(
                    onTap: () async {
                      if (voiceService.isListening) {
                        await voiceService.stopListening();
                      } else {
                        await voiceService.startListening(
                          onPartialResult: (partialText) {
                            _textController.text = partialText;
                          },
                          onFinalResult: (spokenText) {
                            _textController.clear();
                            _sendPrompt(spokenText);
                          },
                        );
                      }
                    },
                    borderRadius: BorderRadius.circular(24),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      padding: const EdgeInsets.all(11),
                      decoration: BoxDecoration(
                        color: voiceService.isListening
                            ? AppColors.danger
                            : pal.card,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: voiceService.isListening
                              ? AppColors.danger
                              : pal.border,
                        ),
                      ),
                      child: Icon(
                        voiceService.isListening
                            ? Icons.mic_rounded
                            : Icons.mic_none_rounded,
                        color: voiceService.isListening
                            ? Colors.white
                            : pal.textPrimary,
                        size: 22,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _textController,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _sendPrompt(),
                      decoration: InputDecoration(
                        hintText: 'Message Iky...',
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 18, vertical: 12),
                        filled: true,
                        fillColor: pal.card,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(28),
                          borderSide: BorderSide(color: pal.border),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Pressable(
                    onTap: (chatProvider.isLoading || chatProvider.isStreaming)
                        ? null
                        : () => _sendPrompt(),
                    borderRadius: BorderRadius.circular(24),
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: pal.pillBg,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Icons.arrow_upward_rounded,
                        color: pal.pillFg,
                        size: 20,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _suggestionChip(IkyPalette pal, String text) {
    return Padding(
      padding: const EdgeInsets.only(right: 8, bottom: 6),
      child: Pressable(
        onTap: () => _sendPrompt(text),
        borderRadius: BorderRadius.circular(20),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: pal.card,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: pal.border),
          ),
          child: Text(
            text,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w500,
              color: pal.textPrimary,
            ),
          ),
        ),
      ),
    );
  }
}
