import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:permission_handler/permission_handler.dart';
import '../services/bluetooth_service.dart';
import '../widgets/bpm_card.dart';

class HeartPage extends StatefulWidget {
  const HeartPage({super.key});

  @override
  State<HeartPage> createState() => _HeartPageState();
}

class _HeartPageState extends State<HeartPage> {
  final HeartBluetoothService btService = HeartBluetoothService();
  List<int> heartRates = [];
  List<DateTime> timestamps = [];
  int currentBpm = 0;
  String status = "Desconectado";
  bool scanning = false;
  List<ScanResult> devices = [];

  StreamSubscription<List<ScanResult>>? scanSubscription;
  bool connected = false;
  bool collecting = false;

  // Controllers
  final TextEditingController nameController = TextEditingController();
  final TextEditingController sectionController = TextEditingController();
  String? selectedFobia;

  DateTime? startTime;
  // Timer? connectionMonitorTimer;

  Future<bool> requestPermissions() async {
    Map<Permission, PermissionStatus> statuses = await [
      Permission.bluetoothScan,
      Permission.bluetoothConnect,
      Permission.location,
    ].request();

    return statuses.values.every((status) => status.isGranted);
  }

  Future<void> startScan() async {
    if (nameController.text.isEmpty ||
        sectionController.text.isEmpty ||
        selectedFobia == null) {
      setState(() {
        status = "Preencha nome, seção e fobia antes de iniciar";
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
      FlutterBluePlus.scanResults.listen((results) {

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
          "SERVICES: ${r.advertisementData.serviceUuids}",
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
        "DISPOSITIVOS FILTRADOS: ${filtered.length}",
      );

      for (final d in filtered) {
        print(
          "FILTRADO => ${d.device.platformName}"
          " (${d.device.remoteId})",
        );
      }

      if (mounted) {
        setState(() {
          devices = filtered;
        });
      }
    });

    await FlutterBluePlus.startScan(
      timeout: const Duration(seconds: 10),
    );
  }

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
        status = "Conectando em ${device.platformName}...";
      });

      await btService.connectToDevice(
        device,
        (bpm) {

          if (!mounted) return;

          setState(() {

            currentBpm = bpm;

            connected = true;

            if (collecting) {
              heartRates.add(bpm);

              timestamps.add(
                DateTime.now(),
              );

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

  // void monitorConnection() {
  //   connectionMonitorTimer?.cancel();
  //   connectionMonitorTimer = Timer.periodic(const Duration(seconds: 2), (_) async {
  //     if (btService.connectedDevice == null) return;
  //     try {
  //       final state = await btService.connectedDevice!.state.first;
  //       if (state != BluetoothDeviceState.connected) {
  //         setState(() => status = "Conexão perdida! Tentando reconectar...");
  //         final device = btService.connectedDevice!;
  //         await btService.disconnect();
  //         await Future.delayed(const Duration(seconds: 1));
  //         await connect(device);
  //       }
  //     } catch (_) {}
  //   });
  // }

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

  void startCollection() {
    if (!connected) {
      setState(() {
        status = "Conecte a cinta primeiro";
      });
      return;
    }

    setState(() {
      heartRates.clear();
      timestamps.clear();

      startTime = DateTime.now();

      collecting = true;

      status = "Coleta iniciada";
    });
  }

  void stopCollection() {
    setState(() {
      collecting = false;

      status = "Coleta finalizada";
    });
  }

  String getStats() {
    if (heartRates.isEmpty) {
      return "Sem dados";
    }

    final min =
        heartRates.reduce((a, b) => a < b ? a : b);

    final max =
        heartRates.reduce((a, b) => a > b ? a : b);

    final avg =
        heartRates.reduce((a, b) => a + b) /
        heartRates.length;

    return
        "Min: $min | "
        "Média: ${avg.toStringAsFixed(1)} | "
        "Máx: $max";
  }

  Future<void> exportData() async {
    if (startTime == null) return;

    final dir = await getApplicationDocumentsDirectory();
    String user = nameController.text.trim().toLowerCase().replaceAll(" ", "_");
    String section = sectionController.text.trim().toLowerCase().replaceAll(" ", "_");
    String fobia = selectedFobia?.trim().toLowerCase() ?? "fobia";

    final file = File('${dir.path}/${user}_${section}_${fobia}.csv');

    String csv ="participant,section,fobia,timestamp,elapsed_seconds,bpm\n";
    for (int i = 0; i < heartRates.length; i++) {
      final timestamp = timestamps[i].toIso8601String();
      final elapsed = timestamps[i].difference(startTime!).inMilliseconds ~/ 1000;
      csv +=
      "$user,"
      "$section,"
      "$fobia,"
      "$timestamp,"
      "$elapsed,"
      "${heartRates[i]}\n";
    }

    await file.writeAsString(csv);
    await Share.shareXFiles([XFile(file.path)], text: "Batimentos - Little Fear");
  }

  void reset() {
    // connectionMonitorTimer?.cancel();
    setState(() {
      heartRates.clear();
      timestamps.clear();
      currentBpm = 0;
      startTime = null;
      status = "Dados resetados";
    });
  }

@override
void dispose() {

  scanSubscription?.cancel();

  btService.disconnect();

  nameController.dispose();

  sectionController.dispose();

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
              Text(status, style: const TextStyle(color: Colors.white60)),
              const SizedBox(height: 20),
              // Nome
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
                child: TextField(
                  controller: nameController,
                  style: const TextStyle(color: Colors.white),
                  decoration: const InputDecoration(
                    labelText: "Nome do usuário",
                    labelStyle: TextStyle(color: Colors.white70),
                    enabledBorder: UnderlineInputBorder(
                      borderSide: BorderSide(color: Colors.white70),
                    ),
                    focusedBorder: UnderlineInputBorder(
                      borderSide: BorderSide(color: Colors.redAccent),
                    ),
                  ),
                ),
              ),
              // Seção
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
                child: TextField(
                  controller: sectionController,
                  style: const TextStyle(color: Colors.white),
                  decoration: const InputDecoration(
                    labelText: "Seção",
                    labelStyle: TextStyle(color: Colors.white70),
                    enabledBorder: UnderlineInputBorder(
                      borderSide: BorderSide(color: Colors.white70),
                    ),
                    focusedBorder: UnderlineInputBorder(
                      borderSide: BorderSide(color: Colors.redAccent),
                    ),
                  ),
                ),
              ),
              // Fobia
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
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
                    DropdownMenuItem(value: "aracnofobia", child: Text("Aracnofobia")),
                    DropdownMenuItem(value: "acrofobia", child: Text("Acrofobia")),
                  ],
                  onChanged: (value) => setState(() => selectedFobia = value),
                ),
              ),
              Expanded(
                child: ListView.builder(
                  itemCount: devices.length,
                  itemBuilder: (context, index) {
                    final r = devices[index];
                    return ListTile(
                      title: Text(
                        r.device.name.isNotEmpty ? r.device.name : "Sem nome",
                        style: const TextStyle(color: Colors.white),
                      ),
                      subtitle: Text(r.device.id.id, style: const TextStyle(color: Colors.white60)),
                      trailing: ElevatedButton(
                        onPressed: () => connect(r.device),
                        child: const Text("Conectar"),
                      ),
                    );
                  },
                ),
              ),
              BpmCard(bpm: currentBpm),
              const SizedBox(height: 10),
              Text(
                getStats(),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                ),
              ),

              const SizedBox(height: 10),
              const SizedBox(height: 20),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [

                  ElevatedButton.icon(
                    onPressed: startScan,
                    icon: const Icon(Icons.search),
                    label: const Text("Buscar"),
                  ),

                  ElevatedButton.icon(
                    onPressed:
                        connected && !collecting
                            ? startCollection
                            : null,
                    icon: const Icon(Icons.play_arrow),
                    label: const Text("Iniciar"),
                  ),

                  ElevatedButton.icon(
                    onPressed:
                        collecting
                            ? stopCollection
                            : null,
                    icon: const Icon(Icons.stop),
                    label: const Text("Parar"),
                  ),

                  ElevatedButton.icon(
                    onPressed:
                        connected
                            ? disconnect
                            : null,
                    icon: const Icon(Icons.bluetooth_disabled),
                    label: const Text("Desconectar"),
                  ),

                  ElevatedButton.icon(
                    onPressed:
                        heartRates.isNotEmpty
                            ? exportData
                            : null,
                    icon: const Icon(Icons.save_alt),
                    label: const Text("Exportar"),
                  ),

                  ElevatedButton.icon(
                    onPressed: reset,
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
