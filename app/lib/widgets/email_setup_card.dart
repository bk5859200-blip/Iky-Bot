import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import '../providers/settings_provider.dart';
import '../theme/app_colors.dart';

/// Guided email setup supporting:
/// - Default: 3-step Gmail App Password flow (2-Step Verification -> App Password -> IMAP Verify)
/// - Alternative: Custom IMAP/SMTP ("Other email provider")
/// - Optional "Continue with Google" shown strictly on developer builds with GOOGLE_WEB_CLIENT_ID
class EmailSetupCard extends StatefulWidget {
  final VoidCallback? onVerified;

  const EmailSetupCard({super.key, this.onVerified});

  @override
  State<EmailSetupCard> createState() => _EmailSetupCardState();
}

class _EmailSetupCardState extends State<EmailSetupCard> {
  final TextEditingController _emailCtrl = TextEditingController();
  final TextEditingController _pwdCtrl = TextEditingController();
  final TextEditingController _hostCtrl = TextEditingController();
  final TextEditingController _portCtrl = TextEditingController(text: '993');

  bool _useOtherProvider = false;
  bool _useSsl = true;
  bool _hidePassword = true;
  bool _verifying = false;
  bool _signingInGoogle = false;
  bool _verifiedOk = false;
  bool _showGmailImapHelp = false;
  String? _statusMsg;

  @override
  void dispose() {
    _emailCtrl.dispose();
    _pwdCtrl.dispose();
    _hostCtrl.dispose();
    _portCtrl.dispose();
    super.dispose();
  }

  Future<void> _openUrl(String url) async {
    await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
  }

  Future<void> _connectGoogle() async {
    setState(() {
      _signingInGoogle = true;
      _statusMsg = null;
      _showGmailImapHelp = false;
    });
    final res = await context.read<SettingsProvider>().connectWithGoogle();
    if (!mounted) return;
    setState(() {
      _signingInGoogle = false;
      _verifiedOk = res.ok;
      _statusMsg = res.message;
      if (res.ok && res.email != null) {
        _emailCtrl.text = res.email!;
        widget.onVerified?.call();
      }
    });
  }

  Future<void> _verify() async {
    if (_verifying) return;
    FocusScope.of(context).unfocus();
    final settings = context.read<SettingsProvider>();
    final rawAddr = _emailCtrl.text.trim();
    final rawPwd = _useOtherProvider
        ? _pwdCtrl.text.trim()
        : _pwdCtrl.text.replaceAll(RegExp(r'\s+'), '');

    if (!_useOtherProvider && _pwdCtrl.text != rawPwd) {
      _pwdCtrl.text = rawPwd;
    }

    setState(() {
      _verifying = true;
      _statusMsg = null;
      _showGmailImapHelp = false;
    });

    final int parsedPort =
        int.tryParse(_portCtrl.text.trim()) ?? (_useSsl ? 993 : 143);
    final res = await settings.verifyAndLinkEmail(
      rawAddr,
      rawPwd,
      imapHost: _useOtherProvider ? _hostCtrl.text.trim() : null,
      imapPort: _useOtherProvider ? parsedPort : null,
      imapUseSsl: _useOtherProvider ? _useSsl : null,
    );
    if (!mounted) return;
    setState(() {
      _verifying = false;
      _verifiedOk = res['ok'] == true;
      _showGmailImapHelp = res['showGmailImapHelp'] == true;
      _statusMsg = (res['message'] ?? '').toString();
    });
    if (res['ok'] == true) {
      widget.onVerified?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    final pal = IkyPalette.of(context);
    final settings = context.watch<SettingsProvider>();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (settings.hasGoogleClientId) ...[
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: _signingInGoogle ? null : _connectGoogle,
              icon: const Icon(Icons.g_mobiledata_rounded, size: 26),
              label: Text(
                _signingInGoogle
                    ? 'Connecting to Google...'
                    : settings.emailConnected
                        ? 'Google Connected (${settings.emailAddress}) ✓'
                        : 'Continue with Google',
              ),
            ),
          ),
          const SizedBox(height: 12),
        ],

        // Provider switcher: Gmail App Password vs Other email provider
        Wrap(
          spacing: 8,
          children: [
            ChoiceChip(
              label: const Text('Gmail App Password'),
              selected: !_useOtherProvider,
              onSelected: (_) => setState(() {
                _useOtherProvider = false;
                _statusMsg = null;
                _showGmailImapHelp = false;
              }),
            ),
            ChoiceChip(
              label: const Text('Other email provider'),
              selected: _useOtherProvider,
              onSelected: (_) => setState(() {
                _useOtherProvider = true;
                _statusMsg = null;
                _showGmailImapHelp = false;
              }),
            ),
          ],
        ),
        const SizedBox(height: 12),

        if (!_useOtherProvider) ...[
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
                  'Step 1: Turn on 2-Step Verification on your Google account.\n'
                  'Step 2: Create a 16-letter App Password named "Iky".\n'
                  'Step 3: Paste your Gmail address and App Password below.',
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
                    onPressed: () =>
                        _openUrl('https://myaccount.google.com/signinoptions/twosv'),
                    icon: const Icon(Icons.security_rounded, size: 16),
                    label: const Text('Turn on 2-Step Verification'),
                  ),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: () =>
                        _openUrl('https://myaccount.google.com/apppasswords'),
                    icon: const Icon(Icons.open_in_new_rounded, size: 16),
                    label: const Text('Create an App Password'),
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
          const SizedBox(height: 10),
          TextField(
            controller: _pwdCtrl,
            obscureText: _hidePassword,
            decoration: InputDecoration(
              labelText: '16-letter App Password',
              hintText: _verifiedOk ? 'Verified & saved' : 'xxxx xxxx xxxx xxxx',
              prefixIcon: const Icon(Icons.key_rounded),
              suffixIcon: IconButton(
                tooltip: _hidePassword ? 'Show' : 'Hide',
                icon: Icon(
                  _hidePassword
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                ),
                onPressed: () =>
                    setState(() => _hidePassword = !_hidePassword),
              ),
            ),
          ),
        ] else ...[
          TextField(
            controller: _hostCtrl,
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(
              labelText: 'IMAP host',
              hintText: 'imap.example.com',
              prefixIcon: Icon(Icons.dns_outlined),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _portCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Port',
                    hintText: '993',
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Row(
                children: [
                  Text(
                    'SSL',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: pal.textPrimary,
                    ),
                  ),
                  Switch(
                    value: _useSsl,
                    onChanged: (v) {
                      setState(() {
                        _useSsl = v;
                        if (_portCtrl.text == '993' && !v) {
                          _portCtrl.text = '143';
                        } else if (_portCtrl.text == '143' && v) {
                          _portCtrl.text = '993';
                        }
                      });
                    },
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _emailCtrl,
            keyboardType: TextInputType.emailAddress,
            decoration: const InputDecoration(
              labelText: 'Username',
              hintText: 'you@example.com',
              prefixIcon: Icon(Icons.person_outline_rounded),
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _pwdCtrl,
            obscureText: _hidePassword,
            decoration: InputDecoration(
              labelText: 'Password',
              prefixIcon: const Icon(Icons.key_rounded),
              suffixIcon: IconButton(
                tooltip: _hidePassword ? 'Show' : 'Hide',
                icon: Icon(
                  _hidePassword
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                ),
                onPressed: () =>
                    setState(() => _hidePassword = !_hidePassword),
              ),
            ),
          ),
        ],

        const SizedBox(height: 12),
        SizedBox(
          width: double.infinity,
          child: ElevatedButton.icon(
            onPressed: _verifying ? null : _verify,
            icon: _verifying
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Icon(
                    _verifiedOk
                        ? Icons.check_circle_rounded
                        : Icons.verified_outlined,
                    size: 18,
                  ),
            label: Text(_verifying ? 'Verifying...' : 'Verify'),
          ),
        ),

        if (_statusMsg != null) ...[
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: _verifiedOk ? pal.tealTint : pal.coralTint,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _statusMsg!,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: pal.textPrimary,
                  ),
                ),
                if (_showGmailImapHelp) ...[
                  const SizedBox(height: 8),
                  TextButton.icon(
                    onPressed: () => _openUrl(
                      'https://mail.google.com/mail/#settings/fwdandpop',
                    ),
                    icon: const Icon(Icons.open_in_new_rounded, size: 16),
                    label: const Text('Open Gmail IMAP Settings'),
                  ),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }
}
