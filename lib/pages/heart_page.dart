import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:permission_handler/permission_handler.dart';

import '../services/bluetooth_service.dart';
import '../services/api_service.dart';
import '../widgets/bpm_card.dart';

class HeartPage extends StatefulWidget {
  const HeartPage({super.key});

  @override
  State<HeartPage> createState() => _HeartPageState();
}

class _HeartPageState extends State<HeartPage> {
  // ============================================================
  // SERVICES
  // ============================================================

  final HeartBluetoothService btService =
      HeartBluetoothService();

  final ApiService apiService = ApiService();

  // ============================================================
  // DADOS DA COLETA
  // ============================================================

  List<int> heartRates = [];
  List<DateTime> timestamps = [];

  int currentBpm = 0;

  DateTime? startTime;

  // ============================================================
  // ESTADO DA INTERFACE
  // ============================================================

  String status = "Desconectado";

  bool scanning = false;
  bool connected = false;
  bool collecting = false;

  List<ScanResult> devices = [];

  StreamSubscription<List<ScanResult>>? scanSubscription;

  // ============================================================
  // DADOS DO PARTICIPANTE
  // ============================================================

  final TextEditingController nameController =
      TextEditingController();

  final TextEditingController sectionController =
      TextEditingController();

  String? selectedFobia;

  // ============================================================
  // SESSÃO DA API
  // ============================================================

  int? activeSessionId;

  // ============================================================
  // BUFFER DE FREQUÊNCIA CARDÍACA
  // ============================================================

  final List<Map<String, dynamic>> heartRateBuffer = [];

  // ============================================================
  // FILA DE LOTES PARA ENVIO
  // ============================================================

  final Queue<List<Map<String, dynamic>>>
      _heartRateQueue =
      Queue<List<Map<String, dynamic>>>();

  bool _sendingHeartRates = false;

  // ============================================================
  // PERMISSÕES
  // ============================================================

  Future<bool> requestPermissions() async {
    Map<Permission, PermissionStatus> statuses =
        await [
      Permission.bluetoothScan,
      Permission.bluetoothConnect,
      Permission.location,
    ].request();

    return statuses.values.every(
      (status) => status.isGranted,
    );
  }

  // ============================================================
  // BLUETOOTH - SCAN
  // ============================================================

  Future<void> startScan() async {
    if (nameController.text.isEmpty ||
        sectionController.text.isEmpty ||
        selectedFobia == null) {
      setState(() {
        status =
            "Preencha nome, seção e fobia antes de iniciar";
      });
      return;
    }

    if (!await requestPermissions()) {
      setState(() {
        status = "Permissões negadas";
      });
      return;
    }

    await FlutterBluePlus.stopScan();
    await scanSubscription?.cancel();

    setState(() {
      scanning = true;
      devices.clear();
      status = "Buscando cinta cardíaca...";
      startTime = DateTime.now();
    });

    scanSubscription =
        FlutterBluePlus.scanResults.listen(
      (results) {
        print("=================================");
        print("SCAN RESULTS: ${results.length}");
        print("=================================");

        for (final r in results) {
          print(
            "DEVICE: ${r.device.platformName} | "
            "ID: ${r.device.remoteId} | "
            "RSSI: ${r.rssi}",
          );

          print(
            "SERVICES: "
            "${r.advertisementData.serviceUuids}",
          );
        }

        final filtered = results.where((r) {
          final name =
              r.device.platformName.toLowerCase();

          // Filtra pelo nome da HS500
          final byName =
              name.contains("27451") ||
              name.contains("hs500");

          // Filtra pelo serviço Heart Rate (180D)
          final byHeartRate =
              r.advertisementData.serviceUuids.any(
            (uuid) => uuid
                .toString()
                .toLowerCase()
                .contains("180d"),
          );

          return byName || byHeartRate;
        }).toList();

        print(
          "DISPOSITIVOS FILTRADOS: "
          "${filtered.length}",
        );

        for (final d in filtered) {
          print(
            "FILTRADO => "
            "${d.device.platformName}"
            " (${d.device.remoteId})",
          );
        }

        if (mounted) {
          setState(() {
            devices = filtered;
          });
        }
      },
    );

    await FlutterBluePlus.startScan(
      timeout: const Duration(seconds: 10),
    );
  }

  // ============================================================
  // BLUETOOTH - CONECTAR
  // ============================================================

  Future<void> connect(BluetoothDevice device) async {
    try {
      setState(() {
        status = "Parando busca...";
        scanning = false;
      });

      await FlutterBluePlus.stopScan();

      await scanSubscription?.cancel();

      await Future.delayed(
        const Duration(milliseconds: 500),
      );

      setState(() {
        status =
            "Conectando em ${device.platformName}...";
      });

      await btService.connectToDevice(
        device,
        (bpm) {
          if (!mounted) return;

          final timestamp = DateTime.now();

          setState(() {
            currentBpm = bpm;

            connected = true;

            if (collecting) {
              // ==================================================
              // 1. MANTÉM O ARMAZENAMENTO LOCAL EXISTENTE
              // ==================================================

              heartRates.add(bpm);
              timestamps.add(timestamp);

              // ==================================================
              // 2. ENVIA PARA O BUFFER DA API
              // ==================================================

              if (activeSessionId != null) {
                addHeartRateMeasurement(
                  bpm,
                  timestamp,
                );
              }

              status = "Coletando dados...";
            }
          });
        },
        (message) {
          if (!mounted) return;

          setState(() {
            status = message;
          });
        },
      );
    } catch (e) {
      setState(() {
        status = "Erro: $e";
      });
    }
  }

  // ============================================================
  // ADICIONAR BPM AO BUFFER
  // ============================================================

  void addHeartRateMeasurement(
    int bpm,
    DateTime timestamp,
  ) {
    heartRateBuffer.add({
      "bpm": bpm,
      "timestamp": timestamp.toIso8601String(),
    });

    print(
      "BUFFER HR => "
      "${heartRateBuffer.length}/5",
    );

    // Quando chegar a 5 medições,
    // transforma em um lote e coloca na fila.
    if (heartRateBuffer.length >= 5) {
      final batch =
          List<Map<String, dynamic>>.from(
        heartRateBuffer.take(5),
      );

      heartRateBuffer.removeRange(0, 5);

      _heartRateQueue.add(batch);

      print(
        "LOTE HR ADICIONADO À FILA => "
        "${batch.length} medições",
      );

      _processHeartRateQueue();
    }
  }

  // ============================================================
  // PROCESSAR FILA DE LOTES
  // ============================================================

  Future<void> _processHeartRateQueue() async {
    if (_sendingHeartRates) {
      return;
    }

    if (activeSessionId == null) {
      return;
    }

    if (_heartRateQueue.isEmpty) {
      return;
    }

    _sendingHeartRates = true;

    try {
      while (_heartRateQueue.isNotEmpty) {
        if (activeSessionId == null) {
          return;
        }

        // Não removemos ainda.
        // Primeiro precisamos garantir que o servidor
        // recebeu corretamente.
        final batch = _heartRateQueue.first;

        print(
          "ENVIANDO LOTE HR => "
          "${batch.length} medições",
        );

        await apiService.sendHeartRates(
          sessionId: activeSessionId!,
          measurements: batch,
        );

        // Só remove depois de o POST ter sucesso.
        _heartRateQueue.removeFirst();

        print(
          "LOTE HR ENVIADO COM SUCESSO",
        );
      }
    } catch (e) {
      print(
        "ERRO AO ENVIAR HR => $e",
      );

      if (mounted) {
        setState(() {
          status =
              "Erro ao enviar dados: $e";
        });
      }

      // O lote continua na fila.
      rethrow;
    } finally {
      _sendingHeartRates = false;
    }
  }

  // ============================================================
  // CRIAR SESSÃO NO BACKEND
  // ============================================================

  Future<void> startSession({
    required int userId,
    required String mapName,
  }) async {
    try {
      setState(() {
        status = "Criando sessão...";
      });

      print(
        "CRIANDO SESSÃO"
      );

      print(
        "USER ID => $userId"
      );

      print(
        "MAP => $mapName"
      );

      final sessionId =
          await apiService.createSession(
        userId: userId,
        mapName: mapName,
      );

      activeSessionId = sessionId;

      // Limpa dados antigos da coleta.
      heartRates.clear();
      timestamps.clear();

      heartRateBuffer.clear();
      _heartRateQueue.clear();

      startTime = DateTime.now();

      setState(() {
        collecting = true;

        status =
            "Coleta iniciada - sessão $sessionId";
      });

      print(
        "SESSÃO CRIADA => $sessionId",
      );
    } catch (e) {
      print(
        "ERRO AO CRIAR SESSÃO => $e",
      );

      if (mounted) {
        setState(() {
          status =
              "Erro ao criar sessão: $e";
        });
      }
    }
  }

  // ============================================================
  // INICIAR COLETA
  // ============================================================

  Future<void> startCollection() async {
    if (!connected) {
      setState(() {
        status =
            "Conecte a cinta primeiro";
      });
      return;
    }

    // ==========================================================
    // TEMPORÁRIO PARA TESTE
    // ==========================================================
    //
    // Depois vamos substituir isso pela lógica que busca
    // o user_id a partir do nome informado.
    //
    // Também vamos substituir o mapName pela origem real
    // do mapa.
    //

    await startSession(
      userId: 1,
      mapName: "spider_room_01",
    );
  }

  // ============================================================
  // PARAR COLETA
  // ============================================================

  Future<void> stopCollection() async {
    if (activeSessionId == null) {
      setState(() {
        collecting = false;
        status = "Coleta finalizada";
      });

      return;
    }

    final sessionId = activeSessionId!;

    setState(() {
      collecting = false;
      status =
          "Enviando dados restantes...";
    });

    try {
      // ==========================================================
      // 1. ENVIA O RESTANTE DO BUFFER
      // ==========================================================

      if (heartRateBuffer.isNotEmpty) {
        final remainingBatch =
            List<Map<String, dynamic>>.from(
          heartRateBuffer,
        );

        heartRateBuffer.clear();

        _heartRateQueue.add(
          remainingBatch,
        );

        print(
          "LOTE FINAL ADICIONADO => "
          "${remainingBatch.length} medições",
        );
      }

      // ==========================================================
      // 2. ESPERA TODOS OS LOTES SEREM ENVIADOS
      // ==========================================================

      await _processHeartRateQueue();

      // ==========================================================
      // 3. FINALIZA A SESSÃO NO BACKEND
      // ==========================================================

      setState(() {
        status =
            "Finalizando sessão...";
      });

      await apiService.finishSession(
        sessionId,
      );

      // ==========================================================
      // 4. LIMPA A SESSÃO ATIVA
      // ==========================================================

      activeSessionId = null;

      heartRateBuffer.clear();
      _heartRateQueue.clear();

      setState(() {
        status =
            "Sessão finalizada";
      });

      print(
        "SESSÃO FINALIZADA => $sessionId",
      );
    } catch (e) {
      print(
        "ERRO AO FINALIZAR SESSÃO => $e",
      );

      if (mounted) {
        setState(() {
          status =
              "Não foi possível finalizar a sessão: $e";
        });
      }

      // IMPORTANTE:
      // Não limpamos activeSessionId.
      //
      // Se houve erro no envio, a sessão continua ativa
      // para podermos tentar novamente.
    }
  }

  // ============================================================
  // DESCONECTAR BLUETOOTH
  // ============================================================

  Future<void> disconnect() async {
    await FlutterBluePlus.stopScan();

    await scanSubscription?.cancel();

    await btService.disconnect();

    setState(() {
      connected = false;
      scanning = false;
      currentBpm = 0;
      status = "Desconectado";
    });
  }

  // ============================================================
  // ESTATÍSTICAS
  // ============================================================

  String getStats() {
    if (heartRates.isEmpty) {
      return "Sem dados";
    }

    final min =
        heartRates.reduce(
      (a, b) => a < b ? a : b,
    );

    final max =
        heartRates.reduce(
      (a, b) => a > b ? a : b,
    );

    final avg =
        heartRates.reduce(
          (a, b) => a + b,
        ) /
        heartRates.length;

    return
        "Min: $min | "
        "Média: ${avg.toStringAsFixed(1)} | "
        "Máx: $max";
  }

  // ============================================================
  // EXPORTAR CSV
  // ============================================================

  Future<void> exportData() async {
    if (startTime == null) return;

    final dir =
        await getApplicationDocumentsDirectory();

    String user =
        nameController.text
            .trim()
            .toLowerCase()
            .replaceAll(" ", "_");

    String section =
        sectionController.text
            .trim()
            .toLowerCase()
            .replaceAll(" ", "_");

    String fobia =
        selectedFobia?.trim().toLowerCase() ??
        "fobia";

    final file = File(
      '${dir.path}/${user}_${section}_${fobia}.csv',
    );

    String csv =
        "participant,section,fobia,"
        "timestamp,elapsed_seconds,bpm\n";

    for (
      int i = 0;
      i < heartRates.length;
      i++
    ) {
      final timestamp =
          timestamps[i].toIso8601String();

      final elapsed =
          timestamps[i]
                  .difference(startTime!)
                  .inMilliseconds ~/
              1000;

      csv +=
          "$user,"
          "$section,"
          "$fobia,"
          "$timestamp,"
          "$elapsed,"
          "${heartRates[i]}\n";
    }

    await file.writeAsString(csv);

    await Share.shareXFiles(
      [XFile(file.path)],
      text: "Batimentos - Little Fear",
    );
  }

  // ============================================================
  // RESET
  // ============================================================

  void reset() {
    setState(() {
      heartRates.clear();
      timestamps.clear();

      heartRateBuffer.clear();
      _heartRateQueue.clear();

      currentBpm = 0;

      startTime = null;

      status = "Dados resetados";
    });
  }

  // ============================================================
  // DISPOSE
  // ============================================================

  @override
  void dispose() {
    scanSubscription?.cancel();

    btService.disconnect();

    apiService.dispose();

    nameController.dispose();
    sectionController.dispose();

    super.dispose();
  }

  // ============================================================
  // INTERFACE
  // ============================================================

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            colors: [
              Colors.black,
              Colors.redAccent,
            ],
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
          ),
        ),
        child: SafeArea(
          child: Column(
            children: [
              const SizedBox(height: 20),

              const Text(
                "HR Monitor - Little Fear",
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.bold,
                  color: Colors.white70,
                ),
              ),

              Text(
                status,
                style: const TextStyle(
                  color: Colors.white60,
                ),
              ),

              const SizedBox(height: 20),

              // ==================================================
              // NOME
              // ==================================================

              Padding(
                padding:
                    const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 10,
                ),
                child: TextField(
                  controller: nameController,
                  style: const TextStyle(
                    color: Colors.white,
                  ),
                  decoration:
                      const InputDecoration(
                    labelText:
                        "Nome do usuário",
                    labelStyle:
                        TextStyle(
                      color: Colors.white70,
                    ),
                    enabledBorder:
                        UnderlineInputBorder(
                      borderSide:
                          BorderSide(
                        color:
                            Colors.white70,
                      ),
                    ),
                    focusedBorder:
                        UnderlineInputBorder(
                      borderSide:
                          BorderSide(
                        color:
                            Colors.redAccent,
                      ),
                    ),
                  ),
                ),
              ),

              // ==================================================
              // SEÇÃO
              // ==================================================

              Padding(
                padding:
                    const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 10,
                ),
                child: TextField(
                  controller:
                      sectionController,
                  style:
                      const TextStyle(
                    color: Colors.white,
                  ),
                  decoration:
                      const InputDecoration(
                    labelText: "Seção",
                    labelStyle:
                        TextStyle(
                      color: Colors.white70,
                    ),
                    enabledBorder:
                        UnderlineInputBorder(
                      borderSide:
                          BorderSide(
                        color:
                            Colors.white70,
                      ),
                    ),
                    focusedBorder:
                        UnderlineInputBorder(
                      borderSide:
                          BorderSide(
                        color:
                            Colors.redAccent,
                      ),
                    ),
                  ),
                ),
              ),

              // ==================================================
              // FOBIA
              // ==================================================

              Padding(
                padding:
                    const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 10,
                ),
                child:
                    DropdownButtonFormField<
                        String>(
                  value: selectedFobia,
                  dropdownColor:
                      Colors.black87,
                  decoration:
                      const InputDecoration(
                    labelText: "Fobia",
                    labelStyle:
                        TextStyle(
                      color:
                          Colors.white70,
                    ),
                    enabledBorder:
                        UnderlineInputBorder(
                      borderSide:
                          BorderSide(
                        color:
                            Colors.white70,
                      ),
                    ),
                  ),
                  style:
                      const TextStyle(
                    color: Colors.white,
                  ),
                  items: const [
                    DropdownMenuItem(
                      value:
                          "aracnofobia",
                      child:
                          Text(
                        "Aracnofobia",
                      ),
                    ),
                    DropdownMenuItem(
                      value:
                          "acrofobia",
                      child:
                          Text(
                        "Acrofobia",
                      ),
                    ),
                  ],
                  onChanged:
                      (value) {
                    setState(() {
                      selectedFobia =
                          value;
                    });
                  },
                ),
              ),

              // ==================================================
              // DISPOSITIVOS
              // ==================================================

              Expanded(
                child:
                    ListView.builder(
                  itemCount:
                      devices.length,
                  itemBuilder:
                      (context, index) {
                    final r =
                        devices[index];

                    return ListTile(
                      title: Text(
                        r.device.name
                                .isNotEmpty
                            ? r.device
                                .name
                            : "Sem nome",
                        style:
                            const TextStyle(
                          color:
                              Colors.white,
                        ),
                      ),
                      subtitle:
                          Text(
                        r.device.id.id,
                        style:
                            const TextStyle(
                          color:
                              Colors.white60,
                        ),
                      ),
                      trailing:
                          ElevatedButton(
                        onPressed:
                            () => connect(
                          r.device,
                        ),
                        child:
                            const Text(
                          "Conectar",
                        ),
                      ),
                    );
                  },
                ),
              ),

              // ==================================================
              // BPM
              // ==================================================

              BpmCard(
                bpm: currentBpm,
              ),

              const SizedBox(
                height: 10,
              ),

              Text(
                getStats(),
                style:
                    const TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                ),
              ),

              const SizedBox(
                height: 20,
              ),

              // ==================================================
              // BOTÕES
              // ==================================================

              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  // Buscar
                  ElevatedButton.icon(
                    onPressed:
                        startScan,
                    icon: const Icon(
                      Icons.search,
                    ),
                    label:
                        const Text(
                      "Buscar",
                    ),
                  ),

                  // Iniciar
                  ElevatedButton.icon(
                    onPressed:
                        connected &&
                                !collecting
                            ? startCollection
                            : null,
                    icon:
                        const Icon(
                      Icons.play_arrow,
                    ),
                    label:
                        const Text(
                      "Iniciar",
                    ),
                  ),

                  // Parar
                  ElevatedButton.icon(
                    onPressed:
                        collecting
                            ? stopCollection
                            : null,
                    icon:
                        const Icon(
                      Icons.stop,
                    ),
                    label:
                        const Text(
                      "Parar",
                    ),
                  ),

                  // Desconectar
                  ElevatedButton.icon(
                    onPressed:
                        connected
                            ? disconnect
                            : null,
                    icon:
                        const Icon(
                      Icons
                          .bluetooth_disabled,
                    ),
                    label:
                        const Text(
                      "Desconectar",
                    ),
                  ),

                  // Exportar
                  ElevatedButton.icon(
                    onPressed:
                        heartRates
                                .isNotEmpty
                            ? exportData
                            : null,
                    icon:
                        const Icon(
                      Icons.save_alt,
                    ),
                    label:
                        const Text(
                      "Exportar",
                    ),
                  ),

                  // Resetar
                  ElevatedButton.icon(
                    onPressed: reset,
                    icon:
                        const Icon(
                      Icons.refresh,
                    ),
                    label:
                        const Text(
                      "Resetar",
                    ),
                  ),
                ],
              ),

              const SizedBox(
                height: 20,
              ),
            ],
          ),
        ),
      ),
    );
  }
}