import 'dart:convert';

import 'package:http/http.dart' as http;

import '../config/api_config.dart';

class ApiService {
  final http.Client _client;

  ApiService({http.Client? client})
      : _client = client ?? http.Client();

  Future<int> createSession({
    required int userId,
    required String mapName,
  }) async {
    final url = Uri.parse(
      '${ApiConfig.baseUrl}/sessions',
    );

    final response = await _client.post(
      url,
      headers: {
        'Content-Type': 'application/json',
      },
      body: jsonEncode({
        'user_id': userId,
        'map_name': mapName,
      }),
    );

    if (response.statusCode < 200 ||
        response.statusCode >= 300) {
      throw Exception(
        'Erro ao criar sessão: '
        '${response.statusCode} - ${response.body}',
      );
    }

    final data = jsonDecode(response.body);

    return data['id'] as int;
  }

  Future<void> sendHeartRates({
    required int sessionId,
    required List<Map<String, dynamic>> measurements,
  }) async {
    final url = Uri.parse(
      '${ApiConfig.baseUrl}/sessions/$sessionId/heart-rate',
    );

    final response = await _client.post(
      url,
      headers: {
        'Content-Type': 'application/json',
      },
      body: jsonEncode({
        'measurements': measurements,
      }),
    );

    if (response.statusCode < 200 ||
        response.statusCode >= 300) {
      throw Exception(
        'Erro ao enviar frequência cardíaca: '
        '${response.statusCode} - ${response.body}',
      );
    }

    final data = jsonDecode(response.body);

    print(
      'API HR => status=${data['status']} '
      'received=${data['received']}',
    );
  }

  Future<void> finishSession(int sessionId) async {
    final url = Uri.parse(
      '${ApiConfig.baseUrl}/sessions/$sessionId/finish',
    );

    final response = await _client.post(
      url,
      headers: {
        'Content-Type': 'application/json',
      },
    );

    if (response.statusCode < 200 ||
        response.statusCode >= 300) {
      throw Exception(
        'Erro ao finalizar sessão: '
        '${response.statusCode} - ${response.body}',
      );
    }

    print(
      'Sessão $sessionId finalizada com sucesso.',
    );
  }

  void dispose() {
    _client.close();
  }
}