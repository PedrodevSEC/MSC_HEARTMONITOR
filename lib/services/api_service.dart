import 'dart:convert';

import 'package:http/http.dart' as http;

import '../config/api_config.dart';

class ApiService {
  final http.Client _client;

  ApiService({http.Client? client}) : _client = client ?? http.Client();

  // ============================================================
  // CRIAR SESSÃO
  // ============================================================

  Future<int> createSession({
    required String userName,
    required String phobia,
  }) async {
    final url = Uri.parse('${ApiConfig.baseUrl}/sessions');
    final payload = {'user_name': userName, 'phobia': phobia};

    print('=================================');
    print('ROTA /sessions chamada');
    print('URL => $url');
    print('PAYLOAD => ${jsonEncode(payload)}');
    print('=================================');

    final response = await _client.post(
      url,
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode(payload),
    );

    print('=================================');
    print('RESPONSE /sessions');
    print('STATUS => ${response.statusCode}');
    print('BODY => ${response.body}');
    print('=================================');

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception(
        'Erro ao criar sessão: '
        '${response.statusCode} - ${response.body}',
      );
    }

    final data = jsonDecode(response.body);

    print('=================================');
    print('SESSÃO CRIADA');
    print('ID => ${data['id']}');
    print('USER => ${data['user_name']}');
    print('SECTION => ${data['section']}');
    print('MAP => ${data['map_name']}');
    print('PHOBIA => ${data['phobia']}');
    print('=================================');

    return data['id'] as int;
  }

  // ============================================================
  // ENVIAR FREQUÊNCIA CARDÍACA
  // ============================================================

  Future<void> sendHeartRates({
    required int sessionId,
    required List<Map<String, dynamic>> measurements,
  }) async {
    final url = Uri.parse(
      '${ApiConfig.baseUrl}/sessions/$sessionId/heart-rate',
    );

    final response = await _client.post(
      url,
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({'measurements': measurements}),
    );

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception(
        'Erro ao enviar frequência cardíaca: '
        '${response.statusCode} - ${response.body}',
      );
    }

    final data = jsonDecode(response.body);

    print(
      'API HR => '
      'status=${data['status']} '
      'received=${data['received']}',
    );
  }

  // ============================================================
  // FINALIZAR SESSÃO
  // ============================================================

  Future<void> finishSession(int sessionId) async {
    final url = Uri.parse('${ApiConfig.baseUrl}/sessions/$sessionId/finish');

    final response = await _client.post(
      url,
      headers: {'Content-Type': 'application/json'},
    );

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception(
        'Erro ao finalizar sessão: '
        '${response.statusCode} - ${response.body}',
      );
    }

    print('Sessão $sessionId finalizada com sucesso.');
  }

  // ============================================================
  // DISPOSE
  // ============================================================

  void dispose() {
    _client.close();
  }
}
