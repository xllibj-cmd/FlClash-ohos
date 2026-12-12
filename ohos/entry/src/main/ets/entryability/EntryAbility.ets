
import { FlutterAbility, FlutterEngine, MethodResult } from '@ohos/flutter_ohos'
import { GeneratedPluginRegistrant } from '../plugins/GeneratedPluginRegistrant'
import { common, contextConstant, StartOptions, Want, bundleManager } from '@kit.AbilityKit'
import { BusinessError } from '@kit.BasicServicesKit'
import { antifraudPicker } from '@kit.DeviceSecurityKit'
import { window } from '@kit.ArkUI'
import { RPCType } from '../extensionAbility/VpnExtAbility'
import { VpnOptions } from '../models/State'
import { Bundle } from '../models/Bundle'
import { rpc } from '@kit.IPCKit'
import { vpnExtension } from '@kit.NetworkKit'
import { Lock } from '../utils/Lock'
import { publishEvent } from '../utils/Event'
import { ChunkedSender, ChunkedReader } from '../utils/Rpc'
import { hiAppEvent } from '@kit.PerformanceAnalysisKit'
import { util } from '@kit.ArkTS'
import ServicePlugin from '../plugins/ServicePlugin'
import AbilityConstant from '@ohos.app.ability.AbilityConstant'
import AppPlugin from '../plugins/AppPlugin'
import DesktopTrayPlugin from '../plugins/DesktopTrayPlugin'
import WifiSsidPlugin from '../plugins/WifiSsidPlugin'
import LinkPlugin from '../plugins/LinkPlugin'
import NavigationPlugin from '../plugins/NavigationPlugin'
import NotificationManager from '../managers/NotificationManager'
import DesktopTray, { TrayMenuState } from '../managers/DesktopTray'
import { isDesktopDevice } from '../utils/Device'

const MAIN_UI_ABILITY_NAME = 'MainUiAbility'
const MAIN_UI_RUNNING_KEY = 'main_ui_running'
const TRAY_ADDED_KEY = 'tray_added'
const EVENT_MAIN_UI_READY = 'flclash.main_ui_ready'
const EVENT_SHOW_MAIN_UI = 'flclash.show_main_ui'
const LAUNCHER_FALLBACK_TIMEOUT_MS = 3000

interface Connection {
  id: number
  remote: rpc.RemoteObject
}

export class CallbackStub extends rpc.RemoteObject {
  private onResult: (data: string | Uint8Array) => void | undefined
  private reader: ChunkedReader = new ChunkedReader()
  constructor(descriptor: string, onResult: (data: string | Uint8Array) => void) {
    super(descriptor)
    this.onResult = onResult
  }

  onRemoteMessageRequest(code: number, send: rpc.MessageSequence, reply: rpc.MessageSequence, option: rpc.MessageOption): boolean | Promise<boolean> {
    const data = this.reader.read(send)
    if (data !== null) {
      if (this.getDescriptor() === 'invokeMethod' || this.getDescriptor() === 'setEventListener') {
        this.onResult(util.TextEncoder.create().encodeInto(data))
      } else {
        this.onResult(data)
      }
    }
    return true
  }
}

export class ResultStub extends rpc.RemoteObject {
  private onResult: (data: number) => void | undefined
  constructor(descriptor: string, onResult: (data: number) => void) {
    super(descriptor)
    this.onResult = onResult
  }

  onRemoteMessageRequest(code: number, send: rpc.MessageSequence, reply: rpc.MessageSequence, option: rpc.MessageOption): boolean | Promise<boolean> {
    const data = send.readLong()
    this.onResult(data)
    return true
  }
}

export default class EntryAbility extends FlutterAbility {
  private sender: ChunkedSender = new ChunkedSender()
  private notificationManager: NotificationManager | undefined
  private connecting: Promise<Connection> | undefined
  private disconnecting: Promise<void> | undefined
  private onDisconnected: ((message: string) => void) | undefined
  private unlock: (() => void) | undefined
  private get lock(): Lock {
    if (!AppStorage.has('ipc_lock')) AppStorage.setOrCreate('ipc_lock', new Lock())
    return AppStorage.get('ipc_lock') as Lock
  }
  private crashed: boolean = false
  private linkPlugin: LinkPlugin = new LinkPlugin()
  private desktopTray: DesktopTray | undefined
  private desktopTrayPlugin: DesktopTrayPlugin | undefined
  private readyHandler: (() => void) | undefined
  private showHandler: ((uri?: string) => void) | undefined
  private launcherTimer: number = -1
  private launcherTerminated: boolean = false
  private launcherBootstrapping: boolean = false
  private pendingLauncherUri: string | undefined
  private notifiedReady: boolean = false

  protected isDesktopLauncher(): boolean {
    return isDesktopDevice()
  }

  configureFlutterEngine(flutterEngine: FlutterEngine): void {
    super.configureFlutterEngine(flutterEngine)
    flutterEngine.getPlugins()?.add(new AppPlugin(this))
    flutterEngine.getPlugins()?.add(new ServicePlugin(this))
    flutterEngine.getPlugins()?.add(new WifiSsidPlugin())
    flutterEngine.getPlugins()?.add(this.linkPlugin)
    flutterEngine.getPlugins()?.add(new NavigationPlugin())
    this.desktopTrayPlugin = new DesktopTrayPlugin(this)
    flutterEngine.getPlugins()?.add(this.desktopTrayPlugin)
    GeneratedPluginRegistrant.registerWith(flutterEngine)
  }

  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    if (this.isDesktopLauncher()) {
      this.handleLauncherWant(want)
      return
    }
    super.onCreate(want, launchParam)
    this.linkPlugin.pushLink(want.uri)
    this.notificationManager = new NotificationManager(this.context)
    this.notificationManager?.subscribe()
    if (isDesktopDevice()) {
      AppStorage.setOrCreate(MAIN_UI_RUNNING_KEY, true)
      this.desktopTray = new DesktopTray(this.context)
      if (AppStorage.get<boolean>(TRAY_ADDED_KEY) === true) {
        this.desktopTray.markAdded()
      }
      this.showHandler = (uri?: string) => {
        if (uri) {
          this.linkPlugin.pushLink(uri)
        }
        this.showFromTray()
      }
      this.context.getApplicationContext().eventHub.on(EVENT_SHOW_MAIN_UI, this.showHandler)
    }

    hiAppEvent.addWatcher({
      name: 'AppCrashWatcher',
      appEventFilters: [
        {
          domain: hiAppEvent.domain.OS,
          names: [hiAppEvent.event.APP_KILLED]
        }
      ],
      onReceive: (domain: string, appEventGroups: Array<hiAppEvent.AppEventGroup>) => {
        for (const eventGroup of appEventGroups) {
          for (const eventInfo of eventGroup.appEventInfos) {
            const reason = eventInfo.params['reason'] as string
            if (reason === 'JsError' || reason === 'CppCrash') {
              this.crashed = true
            } else {
              console.log(`App killed on last run <= ${reason}`)
            }
          }
        }
      }
    })
  }

  onNewWant(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    if (this.isDesktopLauncher()) {
      this.handleLauncherWant(want)
      return
    }
    super.onNewWant(want, launchParam)
    this.linkPlugin.pushLink(want.uri)
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    if (this.isDesktopLauncher()) {
      windowStage.loadContent('pages/Launcher', (err: BusinessError) => {
        if (err && err.code) {
          console.error(`Load launcher page failed <= code=${err.code} ${err.message}`)
        }
      })
      return
    }
    super.onWindowStageCreate(windowStage)
    const tray = this.desktopTray
    if (!tray) {
      return
    }
    try {
      const decideClose = (): Promise<boolean> =>
        this.desktopTrayPlugin?.requestCloseDecision() ?? Promise.resolve(false)
      tray.attachMainWindow(windowStage.getMainWindowSync(), decideClose)
      tray.addToStatusBar().then((added: boolean) => {
        if (added) {
          AppStorage.setOrCreate(TRAY_ADDED_KEY, true)
        }
        tray.listen((action: string) => this.desktopTrayPlugin?.pushAction(action))
      })
    } catch (err) {
      const be = err as BusinessError
      console.error(`Init desktop tray failed <= ${be.message ?? err}`)
    }
  }

  onWindowStageWillDestroy(windowStage: window.WindowStage): void {
    if (this.isDesktopLauncher()) {
      return
    }
    super.onWindowStageWillDestroy(windowStage)
  }

  onWindowStageDestroy(): void {
    if (this.isDesktopLauncher()) {
      return
    }
    super.onWindowStageDestroy()
  }

  onForeground(): void {
    if (this.isDesktopLauncher()) {
      return
    }
    super.onForeground()
    if (isDesktopDevice() && !this.notifiedReady) {
      this.notifiedReady = true
      this.context.getApplicationContext().eventHub.emit(EVENT_MAIN_UI_READY)
    }
  }

  onBackground(): void {
    if (this.isDesktopLauncher()) {
      return
    }
    super.onBackground()
  }

  onDestroy(): void {
    if (this.isDesktopLauncher()) {
      this.cleanupLauncher()
      return
    }
    if (isDesktopDevice()) {
      AppStorage.setOrCreate(MAIN_UI_RUNNING_KEY, false)
      if (this.showHandler) {
        this.context.getApplicationContext().eventHub.off(EVENT_SHOW_MAIN_UI, this.showHandler)
        this.showHandler = undefined
      }
    }
    super.onDestroy()
    this.disconnect()
    this.notificationManager?.unsubscribe()
    this.desktopTray?.unlisten()
  }

  private handleLauncherWant(want: Want): void {
    if (AppStorage.get<boolean>(MAIN_UI_RUNNING_KEY) === true) {
      this.context.getApplicationContext().eventHub.emit(EVENT_SHOW_MAIN_UI, want.uri ?? '')
      this.finishLauncher()
      return
    }
    if (this.launcherBootstrapping) {
      if (want.uri && want.uri.length > 0) {
        this.pendingLauncherUri = want.uri
      }
      return
    }
    this.launcherBootstrapping = true
    this.bootstrapMainUi(want.uri)
  }

  private async bootstrapMainUi(uri?: string): Promise<void> {
    let trayAdded = AppStorage.get<boolean>(TRAY_ADDED_KEY) === true
    if (!trayAdded) {
      const tray = new DesktopTray(this.context)
      trayAdded = await tray.addToStatusBar()
      AppStorage.setOrCreate(TRAY_ADDED_KEY, trayAdded)
    }

    const appEventHub = this.context.getApplicationContext().eventHub
    this.readyHandler = () => {
      if (this.pendingLauncherUri) {
        const pending = this.pendingLauncherUri
        this.pendingLauncherUri = undefined
        appEventHub.emit(EVENT_SHOW_MAIN_UI, pending)
      }
      this.finishLauncher()
    }
    appEventHub.on(EVENT_MAIN_UI_READY, this.readyHandler)
    this.launcherTimer = setTimeout(() => {
      this.finishLauncher()
    }, LAUNCHER_FALLBACK_TIMEOUT_MS)

    const targetWant: Want = {
      bundleName: this.context.applicationInfo.name,
      abilityName: MAIN_UI_ABILITY_NAME,
    }
    const effectiveUri = uri && uri.length > 0 ? uri : this.pendingLauncherUri
    if (effectiveUri) {
      targetWant.uri = effectiveUri
      if (effectiveUri === this.pendingLauncherUri) {
        this.pendingLauncherUri = undefined
      }
    }
    if (trayAdded) {
      const options: StartOptions = {
        processMode: contextConstant.ProcessMode.ATTACH_TO_STATUS_BAR_ITEM,
        startupVisibility: contextConstant.StartupVisibility.STARTUP_SHOW,
      }
      this.context.startAbility(targetWant, options).catch((err: BusinessError) => {
        console.error(`startAbility attach failed <= code=${err.code} ${err.message}`)
        this.context.startAbility(targetWant).catch((fallbackErr: BusinessError) => {
          console.error(`startAbility fallback failed <= code=${fallbackErr.code} ${fallbackErr.message}`)
          this.finishLauncher()
        })
      })
      return
    }
    this.context.startAbility(targetWant).catch((err: BusinessError) => {
      console.error(`startAbility MainUiAbility failed <= code=${err.code} ${err.message}`)
      this.finishLauncher()
    })
  }

  private cleanupLauncher(): void {
    if (this.launcherTimer !== -1) {
      clearTimeout(this.launcherTimer)
      this.launcherTimer = -1
    }
    if (this.readyHandler) {
      this.context.getApplicationContext().eventHub.off(EVENT_MAIN_UI_READY, this.readyHandler)
      this.readyHandler = undefined
    }
  }

  private finishLauncher(): void {
    if (this.launcherTerminated) {
      return
    }
    this.launcherTerminated = true
    this.cleanupLauncher()
    this.context.terminateSelf().catch((err: BusinessError) => {
      console.error(`terminateSelf launcher failed <= code=${err.code} ${err.message}`)
    })
  }

  updateTrayMenu(state: TrayMenuState): void {
    this.desktopTray?.updateMenu(state)
  }

  showFromTray(): void {
    this.desktopTray?.show()
  }

  markTrayExitPending(): void {
    this.desktopTray?.markPendingExit()
  }

  private connect(): Promise<Connection> {
    return (this.disconnecting ?? Promise.resolve()).then(() => {
      return this.lock.acquire(this.context.abilityInfo.name).then((unlock: () => void) => {
        this.unlock = unlock
        const want: Want = {
          bundleName: this.context.applicationInfo.name,
          abilityName: 'VpnExtAbility',
        }
        return vpnExtension.startVpnExtensionAbility(want).then(() => {
          return this.connectService(want, this.context)
        }).catch((err: Error) => {
          if (this.unlock) {
            this.unlock()
            this.unlock = undefined
          }
          this.connecting = undefined
          this.onDisconnected?.(`Failed to connect VpnExtAbility: ${err.message ?? err}`)
          throw err
        })
      })
    })
  }

  private connectService(want: Want, context: common.UIAbilityContext): Promise<Connection> {
    return new Promise((resolve, reject) => {
      let id = -1
      id = context.connectServiceExtensionAbility(want, {
        onConnect: (elementName: bundleManager.ElementName, remote: rpc.RemoteObject) => {
          resolve({id, remote})
        },
        onDisconnect: (elementName: bundleManager.ElementName) => {
          this.connecting = undefined
          if (this.disconnecting) {
            this.disconnecting.finally(() => {
              if (this.unlock) {
                this.unlock()
                this.unlock = undefined
              }
              this.disconnecting = undefined
            })
          } else {
            if (this.unlock) {
              this.unlock()
              this.unlock = undefined
            }
            this.onDisconnected?.(`${elementName.abilityName} disconnected unexpectedly`)
          }
        },
        onFailed: (code: number) => {
          this.connecting = undefined
          reject(new Error(`connectServiceExtensionAbility failed: ${code}`))
        },
      } as common.ConnectOptions)
    })
  }

  private ensureConnected(): Promise<rpc.RemoteObject> {
    if (!this.connecting){
      this.connecting = this.connect()
      publishEvent('SERVICE_YIELD', '')
    }
    return this.connecting.then((connection: Connection) => connection.remote)
  }

  private disconnect(): Promise<void> {
    if (!this.unlock) this.lock.revoke(this.context.abilityInfo.name)

    if (this.connecting) {
      return this.connecting.then((connection: Connection) => {
        if (!this.disconnecting) this.disconnecting = this.context.disconnectServiceExtensionAbility(connection.id)
        return this.disconnecting
      })
    } else {
      if (this.unlock) {
        this.unlock()
        this.unlock = undefined
      }
      return Promise.resolve()
    }
  }

  handleMoveTaskToBack(result: MethodResult): Promise<void> {
    if (this.desktopTray) {
      this.desktopTray.minimize()
      result.success(true)
      return Promise.resolve()
    }
    return this.context.moveAbilityToBackground().catch((err: Error) => {
      console.log(`Call moveAbilityToBackground failed <= ${err.message ?? err}`)
    }).finally(() => {
      result.success(true)
    })
  }

  handleExitApp(result: MethodResult): void {
    this.desktopTray?.markPendingExit()
    result.success(true)
    this.context.terminateSelf().catch((err: Error) => {
      console.error(`Call terminateSelf failed <= ${err.message ?? err}`)
    })
  }

  handleGetPackages(result: MethodResult): Promise<void> {
    if (isDesktopDevice()) {
      result.success('[]')
      return Promise.resolve()
    }
    return antifraudPicker.selectFraudApp(this.context).then((antifraudAppResult: antifraudPicker.AntifraudAppResult) => {
      const bundleList: Bundle[] = []
      for (const singleAntifraudAppInfo of antifraudAppResult.appInfo) {
        bundleList.push({ packageName: singleAntifraudAppInfo.bundleName, label: singleAntifraudAppInfo.label, system: false, internet: true, lastUpdateTime: 0 } as Bundle)
      }
      result.success(JSON.stringify(bundleList))
    }).catch((err: Error) => {
      console.log(`Call getPackages failed <= ${err.message ?? err}`)
      result.success('[]')
    })
  }

  handleInit(callbackStub: CallbackStub): Promise<rpc.RequestResult> {
    return this.ensureConnected().then((remote: rpc.RemoteObject) => {
      const options = new rpc.MessageOption()
      const send = rpc.MessageSequence.create()
      const reply = rpc.MessageSequence.create()
      options.setAsync(true)
      send.writeRemoteObject(callbackStub)
      return remote.sendMessageRequest(RPCType.setEventListener, send, reply, options).finally(() => {
        send.reclaim()
        reply.reclaim()
      })
    })
  }

  handleShutdown(): Promise<void> {
    return this.disconnect()
  }

  handleInvokeMethod(data: string, callbackStub: CallbackStub): Promise<rpc.RequestResult> {
    return this.ensureConnected().then((remote: rpc.RemoteObject) => {
      return this.sender.send(remote, RPCType.invokeMethod, data, (send: rpc.MessageSequence) => {
        send.writeRemoteObject(callbackStub)
      })
    })
  }

  handleStartService(vpnOptions: VpnOptions, runTime: number, resultStub: ResultStub): Promise<rpc.RequestResult> {
    return this.ensureConnected().then((remote: rpc.RemoteObject) => {
      return this.sender.send(remote, RPCType.startService, JSON.stringify(vpnOptions), (send: rpc.MessageSequence) => {
        send.writeLong(runTime)
        send.writeRemoteObject(resultStub)
      })
    })
  }

  handleStopService(resultStub: ResultStub): Promise<rpc.RequestResult> {
    return this.ensureConnected().then((remote: rpc.RemoteObject) => {
      const options = new rpc.MessageOption()
      const send = rpc.MessageSequence.create()
      const reply = rpc.MessageSequence.create()
      options.setAsync(false)
      send.writeRemoteObject(resultStub)
      return remote.sendMessageRequest(RPCType.stopService, send, reply, options).finally(() => {
        send.reclaim()
        reply.reclaim()
      })
    })
  }

  handleGetRunTime(): Promise<number> {
    return this.ensureConnected().then((remote: rpc.RemoteObject) => {
      const options = new rpc.MessageOption()
      const send = rpc.MessageSequence.create()
      const reply = rpc.MessageSequence.create()
      options.setAsync(false)
      return remote.sendMessageRequest(RPCType.getRunTime, send, reply, options).then((requestResult: rpc.RequestResult) => {
        return requestResult.reply.readLong()
      }).finally(() => {
        send.reclaim()
        reply.reclaim()
      })
    })
  }

  setOnDisconnected(callback: (message: string) => void): void {
    this.onDisconnected = callback
  }

  didCrashOnPreviousExecution(): boolean {
    return this.crashed
  }
}
