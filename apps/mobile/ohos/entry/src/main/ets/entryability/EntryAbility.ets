
import { FlutterAbility, FlutterEngine, MethodCall, MethodCallHandler, MethodChannel, MethodResult } from '@ohos/flutter_ohos';
import { vibrator } from '@kit.SensorServiceKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { GeneratedPluginRegistrant } from '../plugins/GeneratedPluginRegistrant';

class HapticHandler implements MethodCallHandler {
  onMethodCall(call: MethodCall, result: MethodResult): void {
    if (call.method !== 'lightImpact' && call.method !== 'selectionClick') {
      result.notImplemented();
      return;
    }
    const duration = call.method === 'lightImpact' ? 20 : 12;
    try {
      vibrator.startVibration({ type: 'time', duration }, { id: 0, usage: 'touch' })
        .then(() => result.success(null))
        .catch((error: BusinessError) => {
          result.error('HAPTIC_FAILED', `${error.code}: ${error.message}`, null);
        });
    } catch (error) {
      const e = error as BusinessError;
      result.error('HAPTIC_FAILED', `${e.code}: ${e.message}`, null);
    }
  }
}

export default class EntryAbility extends FlutterAbility {
  configureFlutterEngine(flutterEngine: FlutterEngine) {
    super.configureFlutterEngine(flutterEngine)
    GeneratedPluginRegistrant.registerWith(flutterEngine)
    const hapticChannel = new MethodChannel(
      flutterEngine.dartExecutor.getBinaryMessenger(),
      'tomuch/haptics'
    );
    hapticChannel.setMethodCallHandler(new HapticHandler());
  }
}
