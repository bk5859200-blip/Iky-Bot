import 'dart:convert';
import 'package:http/http.dart' as http;

class WebSearchService {
  static Future<Map<String, dynamic>> searchWeb(String query) async {
    final clean = query.trim();
    if (clean.isEmpty) {
      return {'query': query, 'summary': 'Empty search query.', 'results': []};
    }

    try {
      final uri = Uri.https('api.duckduckgo.com', '/', {
        'q': clean,
        'format': 'json',
        'no_html': '1',
        'skip_disambig': '1',
      });
      final resp = await http.get(uri).timeout(const Duration(seconds: 10));
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body) as Map<String, dynamic>;
        final abstractText = (data['AbstractText'] as String?)?.trim() ?? '';
        final answer = (data['Answer'] as String?)?.trim() ?? '';
        final related = <Map<String, String>>[];
        for (final topic in (data['RelatedTopics'] as List<dynamic>? ?? [])) {
          if (topic is Map && topic['Text'] != null) {
            related.add({
              'text': topic['Text'].toString(),
              'url': (topic['FirstURL'] ?? '').toString(),
            });
            if (related.length >= 4) break;
          }
        }
        final combined = [answer, abstractText]
            .where((s) => s.isNotEmpty)
            .join(' — ');
        return {
          'status': 'ok',
          'query': clean,
          'summary': combined.isNotEmpty
              ? combined
              : (related.isNotEmpty
                  ? related.map((r) => r['text']).join('\n')
                  : 'No instant answer found for "$clean".'),
          'results': related,
        };
      }
      return {
        'status': 'error',
        'query': clean,
        'summary': 'Search API returned HTTP ${resp.statusCode}.',
        'results': [],
      };
    } catch (e) {
      return {
        'status': 'offline',
        'query': clean,
        'summary': 'Web search unavailable offline ($e).',
        'results': [],
      };
    }
  }
}
