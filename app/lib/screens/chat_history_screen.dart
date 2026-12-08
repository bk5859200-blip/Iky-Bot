import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../providers/chat_provider.dart';
import '../theme/app_colors.dart';
import '../widgets/pressable.dart';

class ChatHistoryScreen extends StatelessWidget {
  const ChatHistoryScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final pal = IkyPalette.of(context);
    final chatProvider = context.watch<ChatProvider>();
    final conversations = chatProvider.conversations;

    return Scaffold(
      backgroundColor: pal.bg,
      appBar: AppBar(
        title: Text(
          'Conversations',
          style: TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w700,
            color: pal.textPrimary,
          ),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: ElevatedButton.icon(
              onPressed: () async {
                await chatProvider.startNewChat();
                if (context.mounted) Navigator.pop(context);
              },
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text('New chat'),
              style: ElevatedButton.styleFrom(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                textStyle:
                    const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: conversations.isEmpty
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(28),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(18),
                        decoration: BoxDecoration(
                          color: pal.tealTint,
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          Icons.chat_bubble_outline_rounded,
                          size: 36,
                          color: pal.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        'No conversations yet',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                          color: pal.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Your chats will appear here automatically.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 14,
                          color: pal.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 20),
                      ElevatedButton(
                        onPressed: () async {
                          await chatProvider.startNewChat();
                          if (context.mounted) Navigator.pop(context);
                        },
                        child: const Text('+ Start New Chat'),
                      ),
                    ],
                  ),
                ),
              )
            : ListView.builder(
                padding:
                    const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                itemCount: conversations.length,
                itemBuilder: (context, index) {
                  final conv = conversations[index];
                  final isActive = conv.id == chatProvider.conversationId;
                  final dateStr = DateFormat('MMM d • h:mm a')
                      .format(conv.updatedAt.toLocal());

                  return Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    decoration: BoxDecoration(
                      color: isActive ? pal.tealTint : pal.card,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: isActive ? AppColors.pastelTeal : pal.border,
                        width: isActive ? 1.5 : 1,
                      ),
                    ),
                    child: Pressable(
                      borderRadius: BorderRadius.circular(20),
                      onTap: () async {
                        await chatProvider.selectConversation(conv.id);
                        if (context.mounted) Navigator.pop(context);
                      },
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: isActive ? pal.card : pal.yellowTint,
                                shape: BoxShape.circle,
                              ),
                              child: Icon(
                                Icons.chat_rounded,
                                size: 18,
                                color: pal.textPrimary,
                              ),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    conv.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 15.5,
                                      fontWeight: FontWeight.w600,
                                      color: pal.textPrimary,
                                    ),
                                  ),
                                  if (conv.lastMessage != null) ...[
                                    const SizedBox(height: 4),
                                    Text(
                                      conv.lastMessage!,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 13.5,
                                        color: pal.textSecondary,
                                      ),
                                    ),
                                  ],
                                  const SizedBox(height: 6),
                                  Text(
                                    '$dateStr • ${conv.messageCount} msgs',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: pal.textTertiary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            IconButton(
                              icon: Icon(
                                Icons.delete_outline_rounded,
                                color: pal.textSecondary,
                                size: 20,
                              ),
                              tooltip: 'Delete',
                              onPressed: () {
                                chatProvider.deleteConversation(conv.id);
                              },
                            ),
                          ],
                        ),
                      ),
                    ),
                  )
                      .animate()
                      .fadeIn(delay: (index * 35).ms, duration: 200.ms)
                      .slideY(begin: 0.05, end: 0);
                },
              ),
      ),
    );
  }
}
