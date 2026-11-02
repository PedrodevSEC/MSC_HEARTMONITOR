import 'dart:async';

import 'package:flutter_blue_plus/flutter_blue_plus.dart';

class HeartBluetoothService {
  BluetoothDevice? connectedDevice;

  StreamSubscription<List<int>>? bpmSubscription;
  StreamSubscription<BluetoothConnectionState>? stateSubscription;

  int _parseHeartRate(List<int> data) {
    if (data.length < 2) return 0;

    final flags = data[0];
    final is16Bit = (flags & 0x01) != 0;

    if (!is16Bit) return data[1];
    if (data.length < 3) return 0;

    return (data[2] << 8) | data[1];
  }

  Future<bool> connectToDevice(
    BluetoothDevice device,
    Function(int bpm) onData,
    Function(String status) onStatus,
  ) async {
    try {
      print('========================================');
      print('INICIANDO CONEXÃO BLE');
      print('DEVICE: ${device.platformName}');
      print('ID: ${device.remoteId}');
      print('========================================');

      onStatus('Parando busca Bluetooth...');
      await FlutterBluePlus.stopScan();
      await disconnect();

      onStatus('Conectando à cinta...');
      await device.connect(timeout: const Duration(seconds: 20));
      connectedDevice = device;
      onStatus('Bluetooth conectado. Identificando serviço cardíaco...');

      await stateSubscription?.cancel();
      stateSubscription = device.connectionState.listen((state) {
        print('BLE STATE => $state');
        if (state == BluetoothConnectionState.disconnected) {
          connectedDevice = null;
          bpmSubscription?.cancel();
          bpmSubscription = null;
          onStatus('Dispositivo desconectado');
        }
      });

      final services = await device.discoverServices();
      print('SERVIÇOS ENCONTRADOS: ${services.length}');

      BluetoothCharacteristic? heartRateCharacteristic;

      for (final service in services) {
        final serviceUuid = service.uuid.toString().toLowerCase();
        print('SERVICE UUID => $serviceUuid');

        if (serviceUuid.contains('180d')) {
          for (final characteristic in service.characteristics) {
            final characteristicUuid =
                characteristic.uuid.toString().toLowerCase();
            print(
              'CHAR UUID => $characteristicUuid '
              'notify=${characteristic.properties.notify} '
              'indicate=${characteristic.properties.indicate} '
              'read=${characteristic.properties.read}',
            );

            if (characteristicUuid.contains('2a37')) {
              heartRateCharacteristic = characteristic;
              break;
            }
          }
        }

        if (heartRateCharacteristic != null) break;
      }

      if (heartRateCharacteristic == null) {
        throw Exception(
          'A cinta conectou, mas não disponibilizou a característica Heart Rate (2A37).',
        );
      }

      if (!heartRateCharacteristic.properties.notify &&
          !heartRateCharacteristic.properties.indicate) {
        throw Exception(
          'A característica 2A37 não oferece notificações nem indicações.',
        );
      }

      // Primeiro assina o stream; depois habilita as notificações para não
      // perder a primeira leitura enviada pela cinta.
      await bpmSubscription?.cancel();
      bpmSubscription = heartRateCharacteristic.onValueReceived.listen(
        (data) {
          print('RAW HEART RATE DATA => $data');
          if (data.isEmpty) return;
          final bpm = _parseHeartRate(data);
          if (bpm > 0) {
            print('BPM => $bpm');
            onData(bpm);
          }
        },
        onError: (error) {
          print('ERRO NO STREAM DE BPM => $error');
          onStatus('Erro ao receber batimentos: $error');
        },
        onDone: () => print('STREAM DE BPM FINALIZADA'),
      );

      await heartRateCharacteristic.setNotifyValue(true);

      print('NOTIFICAÇÕES HEART RATE ATIVADAS');
      onStatus('Monitor cardíaco ativo. Aguardando batimentos...');
      return true;
    } catch (error, stack) {
      print('========================================');
      print('ERRO NA CONEXÃO BLE => $error');
      print(stack);
      print('========================================');

      onStatus('Erro: $error');
      await disconnect();
      return false;
    }
  }

  Future<void> disconnect() async {
    try {
      await bpmSubscription?.cancel();
      await stateSubscription?.cancel();
      bpmSubscription = null;
      stateSubscription = null;

      final device = connectedDevice;
      connectedDevice = null;

      if (device != null) {
        await device.disconnect();
      }
      print('BLE DESCONECTADO');
    } catch (error) {
      print('ERRO AO DESCONECTAR => $error');
    }
  }
}
