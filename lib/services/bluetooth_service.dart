import 'dart:async';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

class HeartBluetoothService {
  BluetoothDevice? connectedDevice;

  StreamSubscription? bpmSubscription;
  StreamSubscription? stateSubscription;

  int _parseHeartRate(List<int> data) {
    if (data.length < 2) {
      return 0;
    }

    final flags = data[0];

    // BPM em 8 bits
    if ((flags & 0x01) == 0) {
      return data[1];
    }

    // BPM em 16 bits
    if (data.length >= 3) {
      return (data[2] << 8) | data[1];
    }

    return data[1];
  }

  Future<void> connectToDevice(
    BluetoothDevice device,
    Function(int bpm) onData,
    Function(String status) onStatus,
  ) async {
    try {
      print("========================================");
      print("INICIANDO CONEXÃO");
      print("DEVICE: ${device.platformName}");
      print("ID: ${device.remoteId}");
      print("========================================");

      onStatus("Parando scan...");

      await FlutterBluePlus.stopScan();

      print("SCAN PARADO");

      await disconnect();

      print("CONEXÕES ANTERIORES ENCERRADAS");

      onStatus("Conectando em ${device.platformName}...");

      print("CHAMANDO device.connect()");

      await device.connect(
        timeout: const Duration(seconds: 15),
      );

      print("CONNECT OK");

      connectedDevice = device;

      onStatus("Conectado!");

      stateSubscription?.cancel();

      stateSubscription = device.connectionState.listen(
        (BluetoothConnectionState state) {
          print("BLE STATE => $state");

          if (state == BluetoothConnectionState.disconnected) {
            print("DISPOSITIVO DESCONECTOU");

            connectedDevice = null;

            onStatus("Dispositivo desconectado");
          }
        },
      );

      print("AGUARDANDO ESTABILIZAÇÃO");

      await Future.delayed(
        const Duration(seconds: 2),
      );

      print("INICIANDO discoverServices()");

      final services = await device.discoverServices();

      print("SERVICES ENCONTRADOS: ${services.length}");

      BluetoothCharacteristic? heartChar;

      for (final service in services) {
        final serviceUuid =
            service.uuid.toString().toLowerCase();

        print("--------------------------------");
        print("SERVICE UUID => $serviceUuid");
        print(
          "CHARACTERISTICS => ${service.characteristics.length}",
        );

        // Serviço Heart Rate
        if (serviceUuid.contains("180d")) {
          print("SERVIÇO HEART RATE ENCONTRADO");

          for (final characteristic
              in service.characteristics) {
            final charUuid =
                characteristic.uuid.toString().toLowerCase();

            print(
              "CHAR UUID => $charUuid "
              "notify=${characteristic.properties.notify} "
              "read=${characteristic.properties.read} "
              "write=${characteristic.properties.write}",
            );

            // Heart Rate Measurement
            if (charUuid.contains("2a37")) {
              print("2A37 ENCONTRADA");

              heartChar = characteristic;

              break;
            }
          }
        }

        if (heartChar != null) {
          break;
        }
      }

      if (heartChar == null) {
        print("ERRO: NÃO ENCONTROU A 2A37");

        onStatus(
          "Característica Heart Rate não encontrada",
        );

        return;
      }

      print("ATIVANDO NOTIFICAÇÕES");

      await heartChar.setNotifyValue(true);

      print("NOTIFICAÇÕES ATIVADAS");

      bpmSubscription?.cancel();

      bpmSubscription = heartChar.lastValueStream.listen(
        (data) {
          print("RAW DATA => $data");

          if (data.isEmpty) {
            return;
          }

          try {
            final bpm = _parseHeartRate(data);

            print("BPM => $bpm");

            onData(bpm);
          } catch (e, stack) {
            print("ERRO PARSE BPM");
            print(e);
            print(stack);
          }
        },
        onError: (e) {
          print("ERRO STREAM BPM => $e");
        },
        onDone: () {
          print("STREAM BPM FINALIZADA");
        },
      );

      print("MONITOR CARDÍACO PRONTO");

      onStatus("Monitor cardíaco ativo");
    } catch (e, stack) {
      print("========================================");
      print("ERRO BLE");
      print(e);
      print(stack);
      print("========================================");

      onStatus("Erro: $e");
    }
  }

  Future<void> disconnect() async {
    try {
      print("DESCONECTANDO");

      await bpmSubscription?.cancel();
      await stateSubscription?.cancel();

      bpmSubscription = null;
      stateSubscription = null;

      if (connectedDevice != null) {
        await connectedDevice!.disconnect();
      }

      connectedDevice = null;

      print("DESCONECTADO");
    } catch (e) {
      print("ERRO AO DESCONECTAR => $e");
    }
  }
}