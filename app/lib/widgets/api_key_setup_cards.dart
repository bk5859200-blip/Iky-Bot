import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import '../services/gemini_agent_service.dart';
import '../services/secret_store_service.dart';
import '../services/voice_service.dart';
import '../theme/app_colors.dart';

/// Shared Gemini API key paste + verify sheet content for Settings and Chat recovery.
class AiKeySetupCard extends StatefulWidget {
  final VoidCallback? onVerified;

  const AiKeySetupCard({super.key, this.onVerified});

  @override
  State<AiKeySetupCard> createState() => _AiKeySetupCardState();
}

class _AiKeySetupCardState extends State<AiKeySetupCard> {
  final TextEditingController _ctrl = TextEditingController();
  bool _hide = true;
  bool _busy = false;
  bool _ok = false;
  String? _statusMsg;
  String? _warn;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _onChanged(String raw) {
    final clean = SecretStoreService.cleanSecretInput(raw);
    setState(() {
      _ok = false;
      _statusMsg = null;
      _warn = (clean.isNotEmpty &&
              !GeminiAgentService.isLikelyGeminiKeyFormat(clean))
          ? "Keys usually start with AIza or AQ. — double-check it, or tap Verify anyway."
          : null;
    });
  }

  Future<void> _paste() async {
    final clip = await Clipboard.getData(Clipboard.kTextPlain);
    final clean = SecretStoreService.cleanSecretInput(clip?.text ?? '');
    if (!mounted || clean.isEmpty) return;
    _ctrl.text = clean;
    _onChanged(clean);
  }

  Future<void> _verify() async {
    if (_busy) return;
    FocusScope.of(context).unfocus();
    final clean = SecretStoreService.cleanSecretInput(_ctrl.text);
    if (clean != _ctrl.text) _ctrl.text = clean;
    setState(() {
      _busy = true;
      _statusMsg = null;
    });
    final agent = context.read<GeminiAgentService?>();
    final res = agent != null
        ? await agent.verifyAndSaveApiKey(clean)
        : const ApiKeyVerifyResult(
            ok: false,
            message: 'Could not verify right now. Please try again.',
          );
    if (!mounted) return;
    setState(() {
      _busy = false;
      _ok = res.ok;
      _statusMsg = res.message;
    });
    if (res.ok) widget.onVerified?.call();
  }

  @override
  Widget build(BuildContext context) {
    final pal = IkyPalette.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        OutlinedButton.icon(
          onPressed: () => launchUrl(
            Uri.parse('https://aistudio.google.com/apikey'),
            mode: LaunchMode.externalApplication,
          ),
          icon: const Icon(Icons.open_in_new_rounded, size: 16),
          label: const Text('Open Google AI Studio'),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _ctrl,
          obscureText: _hide,
          autocorrect: false,
          enableSuggestions: false,
          onChanged: _onChanged,
          decoration: InputDecoration(
            labelText: 'Gemini API key',
            hintText: 'AIza... or AQ....',
            prefixIcon: const Icon(Icons.key_rounded),
            suffixIcon: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextButton(onPressed: _paste, child: const Text('Paste')),
                IconButton(
                  tooltip: _hide ? 'Show' : 'Hide',
                  icon: Icon(_hide
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined),
                  onPressed: () => setState(() => _hide = !_hide),
                ),
              ],
            ),
          ),
        ),
        if (_warn != null) ...[
          const SizedBox(height: 6),
          Text(
            _warn!,
            style: TextStyle(fontSize: 12.5, color: pal.textSecondary),
          ),
        ],
        const SizedBox(height: 12),
        SizedBox(
          width: double.infinity,
          child: ElevatedButton.icon(
            onPressed: _busy ? null : _verify,
            icon: _busy
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Icon(
                    _ok ? Icons.check_circle_rounded : Icons.verified_outlined,
                    size: 18,
                  ),
            label: Text(_busy ? 'Verifying...' : 'Verify'),
          ),
        ),
        if (_statusMsg != null) ...[
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(11),
            decoration: BoxDecoration(
              color: _ok ? pal.tealTint : pal.coralTint,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              _statusMsg!,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: pal.textPrimary,
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// Small neutral badge shown next to Voices when audio playback needs an ElevenLabs key.
class NeedsKeyChip extends StatelessWidget {
  const NeedsKeyChip({super.key});

  @override
  Widget build(BuildContext context) {
    final pal = IkyPalette.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: pal.cardSubtle,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: pal.border),
      ),
      child: Text(
        'Needs key',
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          color: pal.textSecondary,
        ),
      ),
    );
  }
}

/// Opens an inline sheet explaining how to add a free ElevenLabs key and plays
/// a sample in the user's chosen voice immediately after successful verification.
Future<bool> showVoiceKeySetupSheet(
  BuildContext context, {
  String spokenName = '',
  bool playPreviewOnVerify = true,
}) async {
  final pal = IkyPalette.of(context);
  final voice = context.read<VoiceService>();
  final result = await showModalBottomSheet<bool>(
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
              children: [
                Expanded(
                  child: Text(
                    'To hear Iky, add your free ElevenLabs key',
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      color: pal.textPrimary,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Close',
                  onPressed: () => Navigator.pop(ctx, false),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Selected voice: ${voice.selectedVoiceProfile.name}. You can keep text-only mode anytime if you prefer.',
              style: TextStyle(fontSize: 13.5, color: pal.textSecondary),
            ),
            const SizedBox(height: 14),
            VoiceKeySetupCard(
              showGuideSteps: true,
              onVerified: () async {
                await Future.delayed(const Duration(milliseconds: 250));
                if (ctx.mounted) Navigator.pop(ctx, true);
              },
            ),
            const SizedBox(height: 6),
            Center(
              child: TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Skip (text-only mode)'),
              ),
            ),
          ],
        ),
      ),
    ),
  );
  if (result == true && playPreviewOnVerify) {
    final cleanSpoken = spokenName.trim();
    final line = cleanSpoken.isNotEmpty
        ? "Hello $cleanSpoken, I'm Iky. Ready whenever you are."
        : "Hello, I'm Iky. Ready whenever you are.";
    voice.speak(line, isPreview: true);
  }
  return result == true;
}

/// Shared ElevenLabs API key paste + verify sheet content for Settings.
class VoiceKeySetupCard extends StatefulWidget {
  final VoidCallback? onVerified;
  final bool showGuideSteps;

  const VoiceKeySetupCard({
    super.key,
    this.onVerified,
    this.showGuideSteps = true,
  });

  @override
  State<VoiceKeySetupCard> createState() => _VoiceKeySetupCardState();
}

class _VoiceKeySetupCardState extends State<VoiceKeySetupCard> {
  final TextEditingController _ctrl = TextEditingController();
  bool _hide = true;
  bool _busy = false;
  bool _ok = false;
  String? _statusMsg;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _paste() async {
    final clip = await Clipboard.getData(Clipboard.kTextPlain);
    final clean = SecretStoreService.cleanSecretInput(clip?.text ?? '');
    if (!mounted || clean.isEmpty) return;
    _ctrl.text = clean;
    setState(() {
      _ok = false;
      _statusMsg = null;
    });
  }

  Future<void> _verify() async {
    if (_busy) return;
    FocusScope.of(context).unfocus();
    final clean = SecretStoreService.cleanSecretInput(_ctrl.text);
    if (clean != _ctrl.text) _ctrl.text = clean;
    setState(() {
      _busy = true;
      _statusMsg = null;
    });
    final res = await context.read<VoiceService>().verifyAndSaveApiKey(clean);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _ok = res.ok;
      _statusMsg = res.message;
    });
    if (res.ok) widget.onVerified?.call();
  }

  @override
  Widget build(BuildContext context) {
    final pal = IkyPalette.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (widget.showGuideSteps) ...[
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(13),
            decoration: BoxDecoration(
              color: pal.yellowTint,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: pal.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '1. Sign in at elevenlabs.io\n2. Open Profile -> API keys and create a key with Text to Speech permission\n3. Copy and paste it below',
                  style: TextStyle(
                    fontSize: 13,
                    color: pal.textPrimary,
                    height: 1.45,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: () => launchUrl(
                      Uri.parse('https://elevenlabs.io'),
                      mode: LaunchMode.externalApplication,
                    ),
                    icon: const Icon(Icons.open_in_new_rounded, size: 16),
                    label: const Text('Open ElevenLabs'),
                  ),
                ),
              ],
            ),
          ),
        ] else
          OutlinedButton.icon(
            onPressed: () => launchUrl(
              Uri.parse('https://elevenlabs.io'),
              mode: LaunchMode.externalApplication,
            ),
            icon: const Icon(Icons.open_in_new_rounded, size: 16),
            label: const Text('Open ElevenLabs'),
          ),
        const SizedBox(height: 12),
        TextField(
          controller: _ctrl,
          obscureText: _hide,
          autocorrect: false,
          enableSuggestions: false,
          onChanged: (_) => setState(() {
            _ok = false;
            _statusMsg = null;
          }),
          decoration: InputDecoration(
            labelText: 'ElevenLabs API key',
            hintText: 'sk_...',
            prefixIcon: const Icon(Icons.graphic_eq_rounded),
            suffixIcon: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextButton(onPressed: _paste, child: const Text('Paste')),
                IconButton(
                  tooltip: _hide ? 'Show' : 'Hide',
                  icon: Icon(_hide
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined),
                  onPressed: () => setState(() => _hide = !_hide),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        SizedBox(
          width: double.infinity,
          child: ElevatedButton.icon(
            onPressed: _busy ? null : _verify,
            icon: _busy
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Icon(
                    _ok ? Icons.check_circle_rounded : Icons.verified_outlined,
                    size: 18,
                  ),
            label: Text(_busy ? 'Verifying...' : 'Verify'),
          ),
        ),
        if (_statusMsg != null) ...[
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(11),
            decoration: BoxDecoration(
              color: _ok ? pal.tealTint : pal.coralTint,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              _statusMsg!,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: pal.textPrimary,
              ),
            ),
          ),
        ],
      ],
    );
  }
}
