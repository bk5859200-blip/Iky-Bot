import 'dart:convert';
import 'package:enough_mail/enough_mail.dart';
import 'package:http/http.dart' as http;
import 'diagnostic_log_service.dart';
import 'google_auth_service.dart';
import 'secret_store_service.dart';

/// Unified Gmail reader/sender supporting:
/// 1) Primary: Google Sign-In REST API (`https://gmail.googleapis.com/gmail/v1/...`)
/// 2) Fallback: App Password IMAP/SMTP (`enough_mail`)
class EmailService {
  static const String imapHost = 'imap.gmail.com';
  static const int imapPort = 993;
  static const String smtpHost = 'smtp.gmail.com';
  static const int smtpPort = 587;
  static const String gmailApiBase = 'https://gmail.googleapis.com/gmail/v1/users/me';

  final SecretStoreService _secrets;
  final GoogleAuthService? _googleAuth;
  final http.Client? _httpClient;

  EmailService(
    this._secrets, {
    GoogleAuthService? googleAuth,
    http.Client? httpClient,
  })  : _googleAuth = googleAuth,
        _httpClient = httpClient;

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
    final client = ImapClient(isLogEnabled: false);
    try {
      await client
          .connectToServer(imapHost, imapPort, isSecure: true)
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
        'status': 'not_configured',
        'message': 'Connect your Gmail account in Settings first.',
      };
    }

    if (_secrets.hasGoogleAuth) {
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
        return {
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
        'status': 'error',
        'message': 'Could not save draft right now (HTTP ${resp.statusCode}).',
      };
    }

    final addr = _secrets.gmailAddress;
    final pwd = _secrets.gmailAppPassword;
    final builder = MessageBuilder.prepareMultipartAlternativeMessage()
      ..from = [MailAddress(null, addr)]
      ..to = [MailAddress(null, to)]
      ..subject = subject
      ..addTextPlain(body);
    final mimeMsg = builder.buildMimeMessage();

    final client = ImapClient(isLogEnabled: false);
    try {
      await client
          .connectToServer(imapHost, imapPort, isSecure: true)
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
        'status': 'drafted',
        'to': to,
        'subject': subject,
        'message': 'Draft saved in Gmail Drafts for $to.',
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
        'status': 'not_configured',
        'message': 'Connect Gmail in Settings first.',
      };
    }

    if (_secrets.hasGoogleAuth) {
      final raw = _encodeRawMime(
        from: _secrets.googleEmail,
        to: to,
        subject: subject,
        body: body,
      );
      final resp = await _gmailPost('/messages/send', {'raw': raw});
      if (resp.statusCode == 200 || resp.statusCode == 201) {
        return {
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
        'status': 'error',
        'message': 'Could not send email (HTTP ${resp.statusCode}).',
      };
    }

    final addr = _secrets.gmailAddress;
    final pwd = _secrets.gmailAppPassword;
    final builder = MessageBuilder.prepareMultipartAlternativeMessage()
      ..from = [MailAddress(null, addr)]
      ..to = [MailAddress(null, to)]
      ..subject = subject
      ..addTextPlain(body);
    final mimeMsg = builder.buildMimeMessage();

    final smtp = SmtpClient('iky', isLogEnabled: false);
    try {
      await smtp
          .connectToServer(smtpHost, smtpPort, isSecure: false)
          .timeout(const Duration(seconds: 15));
      await smtp.ehlo();
      await smtp.startTls();
      await smtp.authenticate(addr, pwd, AuthMechanism.login);
      final sendRes = await smtp.sendMessage(mimeMsg);
      if (sendRes.isFailedStatus) {
        throw Exception('Could not send email');
      }
      return {
        'status': 'sent',
        'to': to,
        'subject': subject,
        'message': 'Email sent to $to.',
      };
    } finally {
      try {
        await smtp.quit();
      } catch (_) {}
    }
  }

  /// Verifies pasted Gmail + 16-letter App Password (stripping spaces automatically).
  Future<Map<String, dynamic>> verifyCredentials({
    required String address,
    required String appPassword,
  }) async {
    final cleanAddr = address.trim();
    final cleanPwd = appPassword.replaceAll(RegExp(r'\s+'), '');
    if (cleanAddr.isEmpty || !cleanAddr.contains('@')) {
      return {'ok': false, 'message': 'Enter a valid Gmail address.'};
    }
    if (cleanPwd.length < 16) {
      return {
        'ok': false,
        'message': 'Enter your 16-letter Google App Password (spaces are fine).',
      };
    }

    final client = ImapClient(isLogEnabled: false);
    try {
      await client
          .connectToServer(imapHost, imapPort, isSecure: true)
          .timeout(const Duration(seconds: 12));
      await client.login(cleanAddr, cleanPwd).timeout(const Duration(seconds: 10));
      final inbox = await client.selectInbox().timeout(const Duration(seconds: 10));
      return {
        'ok': true,
        'message': 'Gmail connected (${inbox.messagesExists} messages in inbox).',
      };
    } catch (e) {
      final low = e.toString().toLowerCase();
      DiagnosticLogService.instance.log('Email', 'IMAP verify error: ${e.runtimeType}');
      if (low.contains('auth') || low.contains('invalid') || low.contains('credentials')) {
        return {
          'ok': false,
          'message':
              'Wrong email or App Password. Create a 16-letter App Password in Google Security (not your normal Gmail login).',
        };
      }
      if (low.contains('timeout') || low.contains('socket')) {
        return {
          'ok': false,
          'message': 'Could not reach Gmail right now — check your internet connection.',
        };
      }
      return {
        'ok': false,
        'message': 'Could not sign in with that App Password. Double-check it and try again.',
      };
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
