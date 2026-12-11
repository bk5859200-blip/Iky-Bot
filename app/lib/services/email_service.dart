import 'dart:convert';
import 'package:enough_mail/enough_mail.dart';
import 'package:http/http.dart' as http;
import 'diagnostic_log_service.dart';
import 'google_auth_service.dart';
import 'secret_store_service.dart';

class EmailVerifyResult {
  final bool ok;
  final String kind;
  final String message;
  final bool showGmailImapHelp;

  const EmailVerifyResult({
    required this.ok,
    required this.kind,
    required this.message,
    this.showGmailImapHelp = false,
  });

  Map<String, dynamic> toMap() => {
        'ok': ok,
        'kind': kind,
        'message': message,
        'showGmailImapHelp': showGmailImapHelp,
      };
}

/// Unified email reader/sender supporting:
/// 1) App Password / custom IMAP+SMTP (`enough_mail`)
/// 2) Optional Google Sign-In REST API when built with `GOOGLE_WEB_CLIENT_ID`
class EmailService {
  static const String imapHost = 'imap.gmail.com';
  static const int imapPort = 993;
  static const String smtpHost = 'smtp.gmail.com';
  static const int smtpPort = 587;
  static const String gmailApiBase = 'https://gmail.googleapis.com/gmail/v1/users/me';

  final SecretStoreService _secrets;
  final GoogleAuthService? _googleAuth;
  final http.Client? _httpClient;
  final Future<int> Function({
    required String host,
    required int port,
    required bool useSsl,
    required String username,
    required String password,
  })? _imapProbeOverride;

  EmailService(
    this._secrets, {
    GoogleAuthService? googleAuth,
    http.Client? httpClient,
    Future<int> Function({
      required String host,
      required int port,
      required bool useSsl,
      required String username,
      required String password,
    })? imapProbeOverride,
  })  : _googleAuth = googleAuth,
        _httpClient = httpClient,
        _imapProbeOverride = imapProbeOverride;

  bool get isConfigured => _secrets.hasGmail;

  Future<String?> _validAccessToken() async {
    final existing = _secrets.googleAccessToken;
    if (existing.isNotEmpty) return existing;
    return _googleAuth?.refreshAccessToken();
  }

  Future<http.Response> _gmailGet(String pathAndQuery) async {
    var token = await _validAccessToken();
    if (token == null || token.isEmpty) {
      throw Exception('Google access token unavailable');
    }
    final client = _httpClient ?? http.Client();
    try {
      var resp = await client.get(
        Uri.parse('$gmailApiBase$pathAndQuery'),
        headers: {'Authorization': 'Bearer $token'},
      ).timeout(const Duration(seconds: 12));

      if (resp.statusCode == 401 && _googleAuth != null) {
        final refreshed = await _googleAuth!.refreshAccessToken();
        if (refreshed != null && refreshed.isNotEmpty) {
          resp = await client.get(
            Uri.parse('$gmailApiBase$pathAndQuery'),
            headers: {'Authorization': 'Bearer $refreshed'},
          ).timeout(const Duration(seconds: 12));
        }
      }
      return resp;
    } finally {
      if (_httpClient == null) client.close();
    }
  }

  Future<http.Response> _gmailPost(
      String path, Map<String, dynamic> body) async {
    var token = await _validAccessToken();
    if (token == null || token.isEmpty) {
      throw Exception('Google access token unavailable');
    }
    final client = _httpClient ?? http.Client();
    try {
      var resp = await client
          .post(
            Uri.parse('$gmailApiBase$path'),
            headers: {
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json',
            },
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 14));

      if (resp.statusCode == 401 && _googleAuth != null) {
        final refreshed = await _googleAuth!.refreshAccessToken();
        if (refreshed != null && refreshed.isNotEmpty) {
          resp = await client
              .post(
                Uri.parse('$gmailApiBase$path'),
                headers: {
                  'Authorization': 'Bearer $refreshed',
                  'Content-Type': 'application/json',
                },
                body: jsonEncode(body),
              )
              .timeout(const Duration(seconds: 14));
        }
      }
      return resp;
    } finally {
      if (_httpClient == null) client.close();
    }
  }

  Future<List<Map<String, dynamic>>> readUnreadEmails({int maxResults = 5}) async {
    if (!isConfigured) return [];
    if (_secrets.hasGoogleAuth) {
      return _restListMessages(query: 'is:unread', maxResults: maxResults);
    }
    return _searchImap('UNSEEN', maxResults: maxResults);
  }

  Future<List<Map<String, dynamic>>> searchEmails(
    String query, {
    int maxResults = 5,
  }) async {
    if (!isConfigured) return [];
    if (_secrets.hasGoogleAuth) {
      return _restListMessages(query: query.trim(), maxResults: maxResults);
    }
    final sanitized = query.replaceAll('"', '').trim();
    if (sanitized.isEmpty) {
      return _searchImap('ALL', maxResults: maxResults);
    }
    return _searchImap('TEXT "$sanitized"', maxResults: maxResults);
  }

  Future<List<Map<String, dynamic>>> _restListMessages({
    required String query,
    required int maxResults,
  }) async {
    final qParam = query.isEmpty ? '' : '&q=${Uri.encodeQueryComponent(query)}';
    final listResp = await _gmailGet('/messages?maxResults=$maxResults$qParam');
    if (listResp.statusCode != 200) {
      DiagnosticLogService.instance.log(
        'Email',
        'Gmail REST list returned HTTP ${listResp.statusCode}',
      );
      throw Exception('Gmail HTTP ${listResp.statusCode}');
    }
    final data = jsonDecode(listResp.body) as Map<String, dynamic>;
    final rawMsgs = (data['messages'] as List<dynamic>? ?? []);
    if (rawMsgs.isEmpty) return [];

    final results = <Map<String, dynamic>>[];
    for (final item in rawMsgs.take(maxResults)) {
      final id = (item['id'] ?? '').toString();
      if (id.isEmpty) continue;
      final detailResp = await _gmailGet('/messages/$id?format=metadata'
          '&metadataHeaders=Subject&metadataHeaders=From&metadataHeaders=Date');
      if (detailResp.statusCode != 200) continue;
      final d = jsonDecode(detailResp.body) as Map<String, dynamic>;
      final payload = d['payload'] as Map<String, dynamic>? ?? {};
      final headers = (payload['headers'] as List<dynamic>? ?? []);
      String headerVal(String name) {
        for (final h in headers) {
          if ((h['name'] ?? '').toString().toLowerCase() == name.toLowerCase()) {
            return (h['value'] ?? '').toString();
          }
        }
        return '';
      }

      results.add({
        'id': id,
        'sender': headerVal('From').isNotEmpty ? headerVal('From') : 'Unknown sender',
        'subject': headerVal('Subject').isNotEmpty ? headerVal('Subject') : '(No subject)',
        'snippet': (d['snippet'] ?? '').toString(),
        'date': headerVal('Date'),
        'body': (d['snippet'] ?? '').toString(),
      });
    }
    return results;
  }

  Future<List<Map<String, dynamic>>> _searchImap(
    String criteria, {
    required int maxResults,
  }) async {
    final addr = _secrets.gmailAddress;
    final pwd = _secrets.gmailAppPassword;
    final host = _secrets.imapHost;
    final port = _secrets.imapPort;
    final ssl = _secrets.imapUseSsl;
    final client = ImapClient(isLogEnabled: false);
    try {
      await client
          .connectToServer(host, port, isSecure: ssl)
          .timeout(const Duration(seconds: 15));
      await client.login(addr, pwd).timeout(const Duration(seconds: 10));
      await client.selectInbox().timeout(const Duration(seconds: 10));

      final searchRes = await client
          .uidSearchMessages(searchCriteria: criteria)
          .timeout(const Duration(seconds: 12));
      final seq = searchRes.matchingSequence;
      if (seq == null || seq.isEmpty) return [];

      final allIds = seq.toList();
      final recentIds = allIds.reversed.take(maxResults).toList();
      final fetchSeq = MessageSequence.fromIds(recentIds, isUid: true);

      final fetchRes = await client
          .uidFetchMessages(fetchSeq, 'BODY.PEEK[]')
          .timeout(const Duration(seconds: 15));

      final results = <Map<String, dynamic>>[];
      for (final msg in fetchRes.messages.reversed) {
        final msgId = (msg.getHeaderValue('message-id') ?? '').trim();
        final sender = msg.fromEmail ?? msg.decodeSender().join(', ');
        final subject = msg.decodeSubject() ?? '(No subject)';
        final dt = msg.decodeDate()?.toLocal().toString() ?? '';
        var body = msg.decodeTextPlainPart() ?? '';
        if (body.trim().isEmpty) {
          final htmlPart = msg.decodeTextHtmlPart() ?? '';
          body = htmlPart.replaceAll(RegExp(r'<[^>]+>'), ' ');
        }
        final cleanBody = body.trim();
        final compact = cleanBody.replaceAll(RegExp(r'\s+'), ' ');
        final snippet =
            compact.length > 180 ? '${compact.substring(0, 177)}...' : compact;

        results.add({
          'id': msgId.isNotEmpty ? msgId : 'imap_uid_${msg.uid ?? msg.sequenceId}',
          'sender': sender.isNotEmpty ? sender : 'Unknown sender',
          'subject': subject,
          'snippet': snippet,
          'date': dt,
          'body': cleanBody.isNotEmpty ? cleanBody : snippet,
        });
      }
      return results;
    } finally {
      try {
        await client.logout().timeout(const Duration(seconds: 3));
      } catch (_) {}
    }
  }

  String _encodeRawMime({
    required String from,
    required String to,
    required String subject,
    required String body,
  }) {
    final mime = 'From: $from\r\n'
        'To: $to\r\n'
        'Subject: $subject\r\n'
        'Content-Type: text/plain; charset="utf-8"\r\n\r\n'
        '$body';
    return base64UrlEncode(utf8.encode(mime)).replaceAll('=', '');
  }

  Future<Map<String, dynamic>> draftEmail({
    required String to,
    required String subject,
    required String body,
  }) async {
    if (!isConfigured) {
      return {
        'ok': false,
        'id': null,
        'reason': 'Email is not connected yet.',
        'status': 'not_configured',
        'message': 'Connect your email account in Settings first.',
      };
    }

    if (to.trim().isEmpty) {
      return {
        'ok': false,
        'id': null,
        'reason': 'Recipient email address is required.',
        'status': 'error',
        'message': 'Please specify a recipient email address.',
      };
    }

    if (_secrets.hasGoogleAuth) {
      try {
        final raw = _encodeRawMime(
          from: _secrets.googleEmail,
          to: to,
          subject: subject,
          body: body,
        );
        final resp = await _gmailPost('/drafts', {
          'message': {'raw': raw},
        });
        if (resp.statusCode == 200 || resp.statusCode == 201) {
          String? draftId;
          try {
            final parsed = jsonDecode(resp.body) as Map<String, dynamic>;
            draftId = parsed['id']?.toString();
          } catch (_) {}
          return {
            'ok': true,
            'id': draftId ?? 'draft_${DateTime.now().millisecondsSinceEpoch}',
            'reason': 'Draft saved in Gmail.',
            'status': 'drafted',
            'to': to,
            'subject': subject,
            'message': 'Draft saved in Gmail for $to.',
          };
        }
        DiagnosticLogService.instance.log(
          'Email',
          'Gmail REST draft HTTP ${resp.statusCode}',
        );
        return {
          'ok': false,
          'id': null,
          'reason': 'Gmail returned HTTP ${resp.statusCode} when saving draft.',
          'status': 'error',
          'message': 'Could not save draft right now (HTTP ${resp.statusCode}).',
        };
      } catch (e) {
        DiagnosticLogService.instance.log('Email', 'REST draft error: ${e.runtimeType}');
        return {
          'ok': false,
          'id': null,
          'reason': 'Network error while saving Gmail draft (${e.runtimeType}).',
          'status': 'error',
          'message': 'Could not reach Gmail to save draft right now.',
        };
      }
    }

    final addr = _secrets.gmailAddress;
    final pwd = _secrets.gmailAppPassword;
    final host = _secrets.imapHost;
    final port = _secrets.imapPort;
    final ssl = _secrets.imapUseSsl;
    final builder = MessageBuilder.prepareMultipartAlternativeMessage()
      ..from = [MailAddress(null, addr)]
      ..to = [MailAddress(null, to)]
      ..subject = subject
      ..addTextPlain(body);
    final mimeMsg = builder.buildMimeMessage();

    final client = ImapClient(isLogEnabled: false);
    try {
      await client
          .connectToServer(host, port, isSecure: ssl)
          .timeout(const Duration(seconds: 15));
      await client.login(addr, pwd).timeout(const Duration(seconds: 10));
      final mailboxes = await client.listMailboxes();
      Mailbox? drafts;
      for (final mb in mailboxes) {
        if (mb.isDrafts || mb.name.toLowerCase().contains('draft')) {
          drafts = mb;
          break;
        }
      }
      if (drafts != null) {
        await client.selectMailbox(drafts);
      }
      await client.appendMessage(
        mimeMsg,
        targetMailbox: drafts,
        flags: [MessageFlags.draft],
      );
      return {
        'ok': true,
        'id': 'imap_draft_${DateTime.now().millisecondsSinceEpoch}',
        'reason': 'Draft saved in Drafts folder.',
        'status': 'drafted',
        'to': to,
        'subject': subject,
        'message': 'Draft saved in Drafts for $to.',
      };
    } catch (e) {
      DiagnosticLogService.instance.log('Email', 'IMAP draft error: ${e.runtimeType}');
      return {
        'ok': false,
        'id': null,
        'reason': classifyImapError(e, isGmail: host == imapHost).message,
        'status': 'error',
        'message': 'Could not save draft right now.',
      };
    } finally {
      try {
        await client.logout().timeout(const Duration(seconds: 3));
      } catch (_) {}
    }
  }

  Future<Map<String, dynamic>> sendEmailDirect({
    required String to,
    required String subject,
    required String body,
  }) async {
    if (!isConfigured) {
      return {
        'ok': false,
        'id': null,
        'reason': 'Email is not connected yet.',
        'status': 'not_configured',
        'message': 'Connect your email in Settings first.',
      };
    }

    if (to.trim().isEmpty) {
      return {
        'ok': false,
        'id': null,
        'reason': 'Recipient email address is missing.',
        'status': 'error',
        'message': 'Recipient email address is required.',
      };
    }

    if (_secrets.hasGoogleAuth) {
      try {
        final raw = _encodeRawMime(
          from: _secrets.googleEmail,
          to: to,
          subject: subject,
          body: body,
        );
        final resp = await _gmailPost('/messages/send', {'raw': raw});
        if (resp.statusCode == 200 || resp.statusCode == 201) {
          String? msgId;
          try {
            final parsed = jsonDecode(resp.body) as Map<String, dynamic>;
            msgId = parsed['id']?.toString();
          } catch (_) {}
          return {
            'ok': true,
            'id': msgId ?? 'sent_${DateTime.now().millisecondsSinceEpoch}',
            'reason': 'Email sent via Gmail.',
            'status': 'sent',
            'to': to,
            'subject': subject,
            'message': 'Email sent to $to.',
          };
        }
        DiagnosticLogService.instance.log(
          'Email',
          'Gmail REST send HTTP ${resp.statusCode}',
        );
        return {
          'ok': false,
          'id': null,
          'reason': 'Gmail returned HTTP ${resp.statusCode} when sending.',
          'status': 'error',
          'message': 'Could not send email (HTTP ${resp.statusCode}).',
        };
      } catch (e) {
        DiagnosticLogService.instance.log('Email', 'REST send error: ${e.runtimeType}');
        return {
          'ok': false,
          'id': null,
          'reason': 'Network error while sending email (${e.runtimeType}).',
          'status': 'error',
          'message': 'Could not reach Gmail to send right now.',
        };
      }
    }

    final addr = _secrets.gmailAddress;
    final pwd = _secrets.gmailAppPassword;
    final sHost = _secrets.smtpHost;
    final sPort = _secrets.smtpPort;
    final builder = MessageBuilder.prepareMultipartAlternativeMessage()
      ..from = [MailAddress(null, addr)]
      ..to = [MailAddress(null, to)]
      ..subject = subject
      ..addTextPlain(body);
    final mimeMsg = builder.buildMimeMessage();

    final smtp = SmtpClient('iky', isLogEnabled: false);
    try {
      await smtp
          .connectToServer(sHost, sPort, isSecure: sPort == 465)
          .timeout(const Duration(seconds: 15));
      await smtp.ehlo();
      if (sPort != 465) {
        await smtp.startTls();
      }
      await smtp.authenticate(addr, pwd, AuthMechanism.login);
      final sendRes = await smtp.sendMessage(mimeMsg);
      if (sendRes.isFailedStatus) {
        return {
          'ok': false,
          'id': null,
          'reason': 'Mail server rejected the message.',
          'status': 'error',
          'message': 'Could not send email — server rejected it.',
        };
      }
      return {
        'ok': true,
        'id': 'smtp_${DateTime.now().millisecondsSinceEpoch}',
        'reason': 'Email sent via SMTP.',
        'status': 'sent',
        'to': to,
        'subject': subject,
        'message': 'Email sent to $to.',
      };
    } catch (e) {
      DiagnosticLogService.instance.log('Email', 'SMTP send error: ${e.runtimeType}');
      return {
        'ok': false,
        'id': null,
        'reason': classifyImapError(e, isGmail: _secrets.imapHost == imapHost).message,
        'status': 'error',
        'message': 'Could not send email right now.',
      };
    } finally {
      try {
        await smtp.quit();
      } catch (_) {}
    }
  }

  /// Maps IMAP login errors to plain-language guidance without leaking technical text.
  static EmailVerifyResult classifyImapError(
    Object error, {
    bool isGmail = true,
  }) {
    final low = error.toString().toLowerCase();
    if (low.contains('imap') &&
        (low.contains('disabled') ||
            low.contains('not enabled') ||
            low.contains('enable imap'))) {
      return const EmailVerifyResult(
        ok: false,
        kind: 'imap_disabled',
        showGmailImapHelp: true,
        message:
            'IMAP is turned off in Gmail. Enable IMAP in Gmail Forwarding and POP/IMAP settings, then try again.',
      );
    }
    if (low.contains('application-specific') ||
        low.contains('2-step') ||
        low.contains('two-step') ||
        low.contains('web login') ||
        low.contains('log in via your web browser')) {
      return const EmailVerifyResult(
        ok: false,
        kind: 'two_step_off',
        message:
            '2-Step Verification is turned off on that Google account. Turn it on in Step 1, create an App Password, and try again.',
      );
    }
    if (low.contains('workspace') ||
        low.contains('enterprise') ||
        low.contains('admin') ||
        low.contains('policy') ||
        low.contains('organization') ||
        low.contains('not allowed') ||
        low.contains('blocked')) {
      return const EmailVerifyResult(
        ok: false,
        kind: 'account_blocked',
        message:
            'This account type blocks App Passwords. Try another Gmail account, use Other email provider, or skip for now.',
      );
    }
    if (low.contains('auth') ||
        low.contains('invalid') ||
        low.contains('credentials') ||
        low.contains('authenticationfailed') ||
        low.contains('login failed') ||
        low.contains('bad password')) {
      return EmailVerifyResult(
        ok: false,
        kind: 'wrong_password',
        message: isGmail
            ? 'Wrong email or App Password. Create a 16-letter App Password in Step 2 (not your normal Google password).'
            : 'Wrong username or password. Double-check your login details and try again.',
      );
    }
    if (low.contains('timeout') ||
        low.contains('socket') ||
        low.contains('host') ||
        low.contains('connection') ||
        low.contains('failed host lookup')) {
      return const EmailVerifyResult(
        ok: false,
        kind: 'network',
        message:
            'Could not reach the mail server. Check your internet connection or server settings.',
      );
    }
    return EmailVerifyResult(
      ok: false,
      kind: 'other',
      message: isGmail
          ? 'Could not sign in with that App Password. Double-check it and try again.'
          : 'Could not connect to that mail server. Double-check host, port, SSL, and password.',
    );
  }

  /// Verifies pasted Gmail + 16-letter App Password OR custom IMAP server credentials.
  Future<Map<String, dynamic>> verifyCredentials({
    required String address,
    required String appPassword,
    String? host,
    int? port,
    bool? useSsl,
  }) async {
    final cleanAddr = address.trim();
    final effectiveHost =
        (host != null && host.trim().isNotEmpty) ? host.trim() : imapHost;
    final effectivePort = port ?? ((useSsl ?? true) ? imapPort : 143);
    final effectiveSsl = useSsl ?? true;
    final isGmail = effectiveHost.toLowerCase() == imapHost;
    final cleanPwd =
        isGmail ? appPassword.replaceAll(RegExp(r'\s+'), '') : appPassword.trim();

    if (cleanAddr.isEmpty || (isGmail && !cleanAddr.contains('@'))) {
      return EmailVerifyResult(
        ok: false,
        kind: 'validation',
        message: isGmail
            ? 'Enter a valid Gmail address.'
            : 'Enter your email username.',
      ).toMap();
    }
    if (isGmail && cleanPwd.length < 16) {
      return const EmailVerifyResult(
        ok: false,
        kind: 'validation',
        message: 'Enter your 16-letter Google App Password (spaces are fine).',
      ).toMap();
    }
    if (!isGmail && cleanPwd.isEmpty) {
      return const EmailVerifyResult(
        ok: false,
        kind: 'validation',
        message: 'Enter your email password.',
      ).toMap();
    }

    if (_imapProbeOverride != null) {
      try {
        final count = await _imapProbeOverride!(
          host: effectiveHost,
          port: effectivePort,
          useSsl: effectiveSsl,
          username: cleanAddr,
          password: cleanPwd,
        );
        return EmailVerifyResult(
          ok: true,
          kind: 'ok',
          message: 'Email connected ($count messages in inbox).',
        ).toMap();
      } catch (e) {
        return classifyImapError(e, isGmail: isGmail).toMap();
      }
    }

    final client = ImapClient(isLogEnabled: false);
    try {
      await client
          .connectToServer(effectiveHost, effectivePort, isSecure: effectiveSsl)
          .timeout(const Duration(seconds: 12));
      await client
          .login(cleanAddr, cleanPwd)
          .timeout(const Duration(seconds: 10));
      final inbox =
          await client.selectInbox().timeout(const Duration(seconds: 10));
      return EmailVerifyResult(
        ok: true,
        kind: 'ok',
        message:
            'Email connected (${inbox.messagesExists} messages in inbox).',
      ).toMap();
    } catch (e) {
      DiagnosticLogService.instance
          .log('Email', 'IMAP verify error: ${e.runtimeType}');
      return classifyImapError(e, isGmail: isGmail).toMap();
    } finally {
      try {
        await client.logout().timeout(const Duration(seconds: 2));
      } catch (_) {}
    }
  }

  Future<Map<String, dynamic>> testConnection() async {
    if (!isConfigured) {
      return {'ok': false, 'message': 'Email not connected yet.'};
    }
    try {
      final unread = await readUnreadEmails(maxResults: 2);
      return {
        'ok': true,
        'message': unread.isEmpty
            ? 'Connected (${_secrets.activeEmailAddress}) — inbox is clear.'
            : 'Connected (${_secrets.activeEmailAddress}) — ${unread.length} unread.',
      };
    } catch (e) {
      DiagnosticLogService.instance.log('Email', 'Test connection failed: ${e.runtimeType}');
      return {
        'ok': false,
        'message': 'Could not reach inbox — please reconnect in Settings.',
      };
    }
  }
}
