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
  final HeartBluetoothService btService = HeartBluetoothService();

  final ApiService apiService = ApiService();

  List<int> heartRates = [];
  List<DateTime> timestamps = [];

  int currentBpm = 0;

  DateTime? startTime;
  String status = "Desconectado";

  bool scanning = false;
  bool connecting = false;
  bool connected = false;
  bool collecting = false;

  List<ScanResult> devices = [];

  StreamSubscription<List<ScanResult>>? scanSubscription;

  final TextEditingController nameController = TextEditingController();

  String? selectedFobia;

  int? activeSessionId;

  final List<Map<String, dynamic>> heartRateBuffer = [];

  final Queue<List<Map<String, dynamic>>> _heartRateQueue =
      Queue<List<Map<String, dynamic>>>();

  bool _sendingHeartRates = false;

  Future<bool> requestPermissions() async {
    final Map<Permission, PermissionStatus> statuses =
        await [
          Permission.bluetoothScan,
          Permission.bluetoothConnect,
          Permission.location,
        ].request();

    return statuses.values.every((status) => status.isGranted);
  }

  Future<void> startScan() async {
    if (nameController.text.trim().isEmpty) {
      setState(() {
        status = "Preencha o nome do usuário antes de iniciar";
      });
      return;
    }

    if (scanning || connecting || connected) return;

    try {
      final permissionsGranted = await requestPermissions();
      if (!permissionsGranted) {
        if (!mounted) return;
        setState(
          () =>
              status =
                  "Permissões Bluetooth negadas. Verifique as permissões do aplicativo.",
        );
        return;
      }

      final supported = await FlutterBluePlus.isSupported;
      if (!supported) {
        if (!mounted) return;
        setState(
          () =>
              status =
                  "Este aparelho não oferece suporte a Bluetooth Low Energy.",
        );
        return;
      }

      await FlutterBluePlus.stopScan();
      await scanSubscription?.cancel();

      if (!mounted) return;
      setState(() {
        scanning = true;
        devices = [];
        status = "Buscando cinta cardíaca...";
      });

      scanSubscription = FlutterBluePlus.scanResults.listen(
        (results) {
          final Map<String, ScanResult> found = {};

          for (final result in results) {
            final deviceName = result.device.platformName.trim();
            final advertisedName = result.advertisementData.advName.trim();
            final name =
                (deviceName.isNotEmpty ? deviceName : advertisedName)
                    .toLowerCase();

            final hasExpectedName =
                name.contains("27451") || name.contains("hs500");
            final advertisesHeartRate = result.advertisementData.serviceUuids
                .any((uuid) => uuid.toString().toLowerCase().contains("180d"));

            // Mantém a HS500 pelo nome ou qualquer cinta que anuncie o
            // serviço padrão Bluetooth Heart Rate (180D).
            if (hasExpectedName || advertisesHeartRate) {
              found[result.device.remoteId.toString()] = result;
            }
          }

          if (!mounted) return;
          setState(() {
            devices = found.values.toList();
            if (devices.isNotEmpty) {
              status =
                  "${devices.length} dispositivo(s) encontrado(s). Selecione Conectar.";
            }
          });

          print("DISPOSITIVOS COMPATÍVEIS ENCONTRADOS: ${found.length}");
          for (final result in found.values) {
            print(
              "CANDIDATO => nome=${result.device.platformName} "
              "adv=${result.advertisementData.advName} "
              "id=${result.device.remoteId} "
              "rssi=${result.rssi}",
            );
          }
        },
        onError: (error) {
          print("ERRO NO STREAM DE SCAN => $error");
          if (mounted) {
            setState(() {
              scanning = false;
              status = "Erro durante a busca Bluetooth: $error";
            });
          }
        },
      );

      await FlutterBluePlus.startScan(timeout: const Duration(seconds: 12));

      if (!mounted) return;
      setState(() {
        scanning = false;
        status =
            devices.isEmpty
                ? "Nenhuma cinta compatível encontrada. Verifique se ela está ligada e próxima."
                : "${devices.length} dispositivo(s) encontrado(s). Toque em Conectar.";
      });
    } catch (e, stack) {
      print("ERRO AO BUSCAR DISPOSITIVOS => $e");
      print(stack);
      if (!mounted) return;
      setState(() {
        scanning = false;
        status = "Falha ao buscar dispositivos: $e";
      });
    }
  }

  Future<void> connect(BluetoothDevice device) async {
    if (connecting || connected) return;

    setState(() {
      connecting = true;
      scanning = false;
      status =
          "Preparando conexão com ${device.platformName.isNotEmpty ? device.platformName : device.remoteId}...";
    });

    try {
      await FlutterBluePlus.stopScan();
      await scanSubscription?.cancel();
      scanSubscription = null;

      final success = await btService.connectToDevice(
        device,
        (bpm) {
          if (!mounted) return;
          final timestamp = DateTime.now();
          setState(() {
            currentBpm = bpm;
            connected = true;
            if (collecting) {
              heartRates.add(bpm);
              timestamps.add(timestamp);
              if (activeSessionId != null) {
                addHeartRateMeasurement(bpm, timestamp);
              }
              status = "Coletando dados...";
            }
          });
        },
        (message) {
          if (!mounted) return;
          setState(() {
            status = message;
            if (message.toLowerCase().contains("desconectado") ||
                message.toLowerCase().startsWith("erro")) {
              connected = false;
            }
          });
        },
      );

      if (!mounted) return;
      setState(() {
        connected = success;
        connecting = false;
        status =
            success
                ? "Cinta conectada. Aguardando leitura dos batimentos..."
                : status;
      });

      if (!success) {
        print("A CONEXÃO COM A CINTA NÃO FOI CONCLUÍDA.");
      }
    } catch (e, stack) {
      print("ERRO AO CONECTAR => $e");
      print(stack);
      if (!mounted) return;
      setState(() {
        connecting = false;
        connected = false;
        status = "Erro ao conectar: $e";
      });
    }
  }

  void addHeartRateMeasurement(int bpm, DateTime timestamp) {
    heartRateBuffer.add({"bpm": bpm, "timestamp": timestamp.toIso8601String()});

    print(
      "BUFFER HR => "
      "${heartRateBuffer.length}/5",
    );

    // Quando chegar a 5 medições,
    // cria um lote e coloca na fila.
    if (heartRateBuffer.length >= 5) {
      final batch = List<Map<String, dynamic>>.from(heartRateBuffer.take(5));

      heartRateBuffer.removeRange(0, 5);

      _heartRateQueue.add(batch);

      print(
        "LOTE HR ADICIONADO À FILA => "
        "${batch.length} medições",
      );

      _processHeartRateQueue();
    }
  }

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

        final batch = _heartRateQueue.first;

        print(
          "ENVIANDO LOTE HR => "
          "${batch.length} medições",
        );

        await apiService.sendHeartRates(
          sessionId: activeSessionId!,
          measurements: batch,
        );

        _heartRateQueue.removeFirst();

        print("LOTE HR ENVIADO COM SUCESSO");
      }
    } catch (e) {
      print("ERRO AO ENVIAR HR => $e");

      if (mounted) {
        setState(() {
          status = "Erro ao enviar dados: $e";
        });
      }
    } finally {
      _sendingHeartRates = false;
    }
  }

  Future<void> startSession({required String userName}) async {
    try {
      setState(() {
        status = "Criando sessão...";
      });

      print("=================================");
      print("CRIANDO NOVA SESSÃO");
      print("USER NAME => $userName");
      print("=================================");

      final sessionId = await apiService.createSession(
        userName: nameController.text.trim(),
        phobia: selectedFobia!,
      );

      activeSessionId = sessionId;
      heartRates.clear();
      timestamps.clear();

      heartRateBuffer.clear();
      _heartRateQueue.clear();

      startTime = DateTime.now();

      if (!mounted) return;

      setState(() {
        collecting = true;

        status = "Coleta iniciada - sessão $sessionId";
      });

      print("SESSÃO CRIADA => $sessionId");
    } catch (e) {
      print("ERRO AO CRIAR SESSÃO => $e");

      if (mounted) {
        setState(() {
          collecting = false;
          status = "Erro ao criar sessão: $e";
        });
      }
    }
  }

  Future<void> startCollection() async {
    if (!connected) {
      setState(() {
        status = "Conecte a cinta primeiro";
      });
      return;
    }

    if (collecting || activeSessionId != null) {
      return;
    }

    final userName = nameController.text.trim();

    if (userName.isEmpty) {
      setState(() {
        status = "Informe o nome do usuário";
      });
      return;
    }

    if (selectedFobia == null) {
      setState(() {
        status = "Selecione a fobia";
      });
      return;
    }

    await startSession(userName: userName);
  }

  Future<void> stopCollection() async {
    if (activeSessionId == null) {
      if (mounted) {
        setState(() {
          collecting = false;
          status = "Nenhuma sessão ativa";
        });
      }

      return;
    }

    // Guarda o ID da sessão atual.
    final sessionId = activeSessionId!;

    print("=================================");
    print("PARANDO SESSÃO");
    print("SESSION ID => $sessionId");
    print("=================================");

    if (mounted) {
      setState(() {
        collecting = false;
        status = "Enviando dados restantes...";
      });
    }

    try {
      if (heartRateBuffer.isNotEmpty) {
        final remainingBatch = List<Map<String, dynamic>>.from(heartRateBuffer);

        heartRateBuffer.clear();

        _heartRateQueue.add(remainingBatch);

        print(
          "LOTE FINAL ADICIONADO => "
          "${remainingBatch.length} medições",
        );
      }

      if (mounted) {
        setState(() {
          status = "Enviando dados da sessão...";
        });
      }

      await _processHeartRateQueue();

      if (_heartRateQueue.isNotEmpty) {
        throw Exception("Ainda existem dados na fila de envio.");
      }

      if (mounted) {
        setState(() {
          status = "Finalizando sessão...";
        });
      }

      await apiService.finishSession(sessionId);

      activeSessionId = null;

      heartRateBuffer.clear();
      _heartRateQueue.clear();

      if (mounted) {
        setState(() {
          collecting = false;
          status =
              "Sessão $sessionId finalizada - "
              "aguardando próxima";
        });
      }

      print("=================================");
      print("SESSÃO FINALIZADA");
      print("SESSION ID => $sessionId");
      print("AGUARDANDO PRÓXIMA SESSÃO");
      print("=================================");
    } catch (e) {
      print("ERRO AO FINALIZAR SESSÃO => $e");

      if (mounted) {
        setState(() {
          collecting = false;
          status = "Não foi possível finalizar a sessão: $e";
        });
      }
    }
  }

  Future<void> disconnect() async {
    await FlutterBluePlus.stopScan();

    await scanSubscription?.cancel();

    await btService.disconnect();

    if (mounted) {
      setState(() {
        connected = false;
        connecting = false;
        scanning = false;
        currentBpm = 0;

        status = "Desconectado";
      });
    }
  }

  String getStats() {
    if (heartRates.isEmpty) {
      return "Sem dados";
    }

    final min = heartRates.reduce((a, b) => a < b ? a : b);

    final max = heartRates.reduce((a, b) => a > b ? a : b);

    final avg = heartRates.reduce((a, b) => a + b) / heartRates.length;

    return "Min: $min | "
        "Média: ${avg.toStringAsFixed(1)} | "
        "Máx: $max";
  }

  Future<void> exportData() async {
    if (startTime == null) {
      return;
    }

    if (heartRates.isEmpty) {
      return;
    }

    final dir = await getApplicationDocumentsDirectory();

    final user = nameController.text.trim().toLowerCase().replaceAll(" ", "_");

    final fobia = selectedFobia?.trim().toLowerCase() ?? "fobia";

    final file = File('${dir.path}/${user}_${fobia}.csv');

    String csv =
        "participant,fobia,"
        "timestamp,elapsed_seconds,bpm\n";

    for (int i = 0; i < heartRates.length; i++) {
      final timestamp = timestamps[i].toIso8601String();

      final elapsed =
          timestamps[i].difference(startTime!).inMilliseconds ~/ 1000;

      csv +=
          "$user,"
          "$fobia,"
          "$timestamp,"
          "$elapsed,"
          "${heartRates[i]}\n";
    }

    await file.writeAsString(csv);

    await Share.shareXFiles([
      XFile(file.path),
    ], text: "Batimentos - Little Fear");
  }

  void reset() {
    if (collecting || activeSessionId != null) {
      setState(() {
        status = "Finalize a sessão antes de resetar";
      });

      return;
    }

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

  @override
  void dispose() {
    scanSubscription?.cancel();

    btService.disconnect();

    apiService.dispose();

    nameController.dispose();

    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            colors: [Colors.black, Colors.redAccent],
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

              const SizedBox(height: 5),

              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Text(
                  status,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white60),
                ),
              ),

              const SizedBox(height: 20),

              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 10,
                ),
                child: TextField(
                  controller: nameController,
                  enabled: !collecting,
                  style: const TextStyle(color: Colors.white),
                  decoration: const InputDecoration(
                    labelText: "Nome do usuário",
                    labelStyle: TextStyle(color: Colors.white70),
                    hintText: "Ex.: JoaoS",
                    hintStyle: TextStyle(color: Colors.white38),
                    enabledBorder: UnderlineInputBorder(
                      borderSide: BorderSide(color: Colors.white70),
                    ),
                    focusedBorder: UnderlineInputBorder(
                      borderSide: BorderSide(color: Colors.redAccent),
                    ),
                    disabledBorder: UnderlineInputBorder(
                      borderSide: BorderSide(color: Colors.white30),
                    ),
                  ),
                ),
              ),

              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 10,
                ),
                child: DropdownButtonFormField<String>(
                  value: selectedFobia,
                  dropdownColor: Colors.black87,
                  decoration: const InputDecoration(
                    labelText: "Fobia",
                    labelStyle: TextStyle(color: Colors.white70),
                    enabledBorder: UnderlineInputBorder(
                      borderSide: BorderSide(color: Colors.white70),
                    ),
                  ),
                  style: const TextStyle(color: Colors.white),
                  items: const [
                    DropdownMenuItem(
                      value: "aracnofobia",
                      child: Text("Aracnofobia"),
                    ),
                    DropdownMenuItem(
                      value: "acrofobia",
                      child: Text("Acrofobia"),
                    ),
                  ],
                  onChanged:
                      collecting
                          ? null
                          : (value) {
                            setState(() {
                              selectedFobia = value;
                            });
                          },
                ),
              ),

              if (!connected)
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 220),
                  child:
                      devices.isEmpty
                          ? const Padding(
                            padding: EdgeInsets.all(20),
                            child: Text(
                              "Nenhuma cinta listada.",
                              style: TextStyle(color: Colors.white70),
                            ),
                          )
                          : Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 12,
                            ),
                            child: ListView.separated(
                              shrinkWrap: true,
                              itemCount: devices.length,
                              separatorBuilder:
                                  (context, index) => const SizedBox(height: 8),
                              itemBuilder: (context, index) {
                                final result = devices[index];
                                final device = result.device;

                                final name =
                                    device.platformName.isNotEmpty
                                        ? device.platformName
                                        : result
                                            .advertisementData
                                            .advName
                                            .isNotEmpty
                                        ? result.advertisementData.advName
                                        : "Cinta cardíaca";

                                return Card(
                                  color: Colors.black.withOpacity(0.55),
                                  child: ListTile(
                                    leading: const Icon(
                                      Icons.bluetooth,
                                      color: Colors.lightBlueAccent,
                                      size: 30,
                                    ),
                                    title: Text(
                                      name,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                    subtitle: Text(
                                      "ID: ${device.remoteId}\nSinal: ${result.rssi} dBm",
                                      style: const TextStyle(
                                        color: Colors.white70,
                                      ),
                                    ),
                                    trailing:
                                        connecting
                                            ? const SizedBox(
                                              width: 90,
                                              child: Center(
                                                child: SizedBox(
                                                  width: 18,
                                                  height: 18,
                                                  child:
                                                      CircularProgressIndicator(
                                                        strokeWidth: 2,
                                                        color: Colors.white,
                                                      ),
                                                ),
                                              ),
                                            )
                                            : ElevatedButton(
                                              onPressed: () => connect(device),
                                              child: const Text("Conectar"),
                                            ),
                                  ),
                                );
                              },
                            ),
                          ),
                )
              else
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    "Cinta conectada",
                    style: TextStyle(
                      color: Colors.white70,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),

              BpmCard(bpm: currentBpm, compact: connected),

              const SizedBox(height: 10),

              Text(
                getStats(),
                style: const TextStyle(color: Colors.white, fontSize: 16),
              ),

              const SizedBox(height: 20),

              Wrap(
                spacing: 10,
                runSpacing: 10,
                alignment: WrapAlignment.center,
                children: [
                  ElevatedButton.icon(
                    onPressed:
                        (collecting || scanning || connecting || connected)
                            ? null
                            : startScan,
                    icon: const Icon(Icons.search),
                    label: const Text("Buscar"),
                  ),

                  ElevatedButton.icon(
                    onPressed:
                        connected && !collecting && activeSessionId == null
                            ? startCollection
                            : null,
                    icon: const Icon(Icons.play_arrow),
                    label: const Text("Iniciar"),
                  ),

                  ElevatedButton.icon(
                    onPressed:
                        collecting && activeSessionId != null
                            ? stopCollection
                            : null,
                    icon: const Icon(Icons.stop),
                    label: const Text("Parar"),
                  ),

                  ElevatedButton.icon(
                    onPressed: connected ? disconnect : null,
                    icon: const Icon(Icons.bluetooth_disabled),
                    label: const Text("Desconectar"),
                  ),

                  ElevatedButton.icon(
                    onPressed: heartRates.isNotEmpty ? exportData : null,
                    icon: const Icon(Icons.save_alt),
                    label: const Text("Exportar"),
                  ),

                  ElevatedButton.icon(
                    onPressed:
                        !collecting && activeSessionId == null ? reset : null,
                    icon: const Icon(Icons.refresh),
                    label: const Text("Resetar"),
                  ),
                ],
              ),

              const SizedBox(height: 20),
            ],
          ),
        ),
      ),
    );
  }
}
