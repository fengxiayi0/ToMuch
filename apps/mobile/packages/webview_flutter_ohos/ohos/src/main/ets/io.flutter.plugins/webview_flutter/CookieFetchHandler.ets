import { MethodCall, MethodCallHandler, MethodResult } from '@ohos/flutter_ohos';
import web_webview from '@ohos.web.webview';
import Log from '@ohos/flutter_ohos/src/main/ets/util/Log';

const TAG: string = 'CookieFetchHandler';

/// Exposes ArkWeb's fetchCookie to the app because ArkWeb cannot enumerate
/// cookies through the standard webview_flutter API. Returns the Cookie
/// request header for a URL, including HttpOnly cookies.
export class CookieFetchHandler implements MethodCallHandler {
  onMethodCall(call: MethodCall, result: MethodResult): void {
    if (call.method !== 'fetchCookie') {
      result.notImplemented();
      return;
    }
    const url = call.argument('url') as string;
    if (!url) {
      result.error('INVALID_ARGUMENT', 'url is required', null);
      return;
    }
    web_webview.WebCookieManager.fetchCookie(url)
      .then((cookie: string) => result.success(cookie))
      .catch((error: Error) => {
        Log.e(TAG, 'fetchCookie failed: ' + JSON.stringify(error));
        result.error('FETCH_COOKIE_FAILED', `${error}`, null);
      });
  }
}
