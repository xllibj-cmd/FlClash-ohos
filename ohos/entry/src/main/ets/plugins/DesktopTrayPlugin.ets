import {
  Any,
  FlutterPlugin,
  FlutterPluginBinding,
  MethodCall,
  MethodCallHandler,
  MethodChannel,
  MethodResult,
} from '@ohos/flutter_ohos'
import { parseTrayMenuState } from '../managers/DesktopTray'
import EntryAbility from '../entryability/EntryAbility'

export default class DesktopTrayPlugin implements FlutterPlugin, MethodCallHandler {
  private parent: EntryAbility
  private channel: MethodChannel | undefined
  private listening: boolean = false
  private pending: string[] = []

  constructor(entryAbility: EntryAbility) {
    this.parent = entryAbility
  }

  getUniqueClassName(): string {
    return 'DesktopTrayPlugin'
  }

  onAttachedToEngine(binding: FlutterPluginBinding): void {
    this.channel = new MethodChannel(binding.getBinaryMessenger(), 'com.follow.clash/desktop_tray')
    this.channel.setMethodCallHandler(this)
  }

  onDetachedFromEngine(_binding: FlutterPluginBinding): void {
    this.listening = false
    if (this.channel != null) {
      this.channel.setMethodCallHandler(null)
    }
    this.channel = undefined
  }

  pushAction(action: string): void {
    if (this.listening && this.channel != null) {
      this.invokeAction(action)
    } else {
      this.pending.push(action)
    }
  }

  private invokeAction(action: string): void {
    const args = new Map<string, Object>()
    args.set('action', action)
    this.channel?.invokeMethod('action', args)
  }

  requestCloseDecision(): Promise<boolean> {
    const channel = this.channel
    if (!this.listening || channel == null) {
      return Promise.resolve(false)
    }
    return new Promise<boolean>((resolve: (prevent: boolean) => void) => {
      const callback: MethodResult = {
        success: (result: Any): void => {
          resolve(result === true)
        },
        error: (_code: string, _message: string, _details: Any): void => {
          resolve(false)
        },
        notImplemented: (): void => {
          resolve(false)
        },
      }
      channel.invokeMethod('shouldClose', null, callback)
    })
  }

  onMethodCall(call: MethodCall, result: MethodResult): void {
    switch (call.method) {
      case 'listen': {
        this.listening = true
        const items = this.pending.slice()
        this.pending = []
        for (const action of items) {
          this.invokeAction(action)
        }
        result.success(true)
        break
      }
      case 'updateState': {
        this.parent.updateTrayMenu(parseTrayMenuState(call.args))
        result.success(true)
        break
      }
      case 'show':
        this.parent.showFromTray()
        result.success(true)
        break
      case 'shutdown':
        this.parent.markTrayExitPending()
        result.success(true)
        break
      default:
        result.notImplemented()
    }
  }
}
