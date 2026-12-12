import { statusBarManager } from '@kit.DeskTopExtensionKit'
import { common, Want } from '@kit.AbilityKit'
import { window } from '@kit.ArkUI'
import { image } from '@kit.ImageKit'
import { emitter } from '@kit.BasicServicesKit'

const MENU_SHOW = 'show'
const MENU_TOGGLE = 'toggle'
const MENU_EXIT = 'exit'
const MENU_MODE = 'mode'
const MODES: string[] = ['rule', 'global', 'direct']
const TRAY_ICON_WHITE = 'tray_white.png'
const TRAY_ICON_BLACK = 'tray_black.png'
const CLOSE_DECISION_TIMEOUT_MS = 5000

export interface TrayMenuState {
  isStart: boolean
  mode: string
}

export function parseTrayMenuState(args: Object | null | undefined): TrayMenuState {
  const fallback: TrayMenuState = { isStart: false, mode: MODES[0] }
  if (!args) {
    return fallback
  }
  try {
    const map = args as Map<string, Object>
    const mode = `${map.get('mode') ?? MODES[0]}`
    return {
      isStart: map.get('isStart') === true,
      mode: MODES.indexOf(mode) >= 0 ? mode : MODES[0],
    }
  } catch (_err) {
    return fallback
  }
}

export default class DesktopTray {
  private context: common.UIAbilityContext
  private mainWindow: window.Window | undefined
  private closeDecision: (() => Promise<boolean>) | undefined
  private rightMenuHandler: ((data: emitter.EventData) => void) | undefined
  private iconClickHandler: ((data: emitter.EventData) => void) | undefined
  private added: boolean = false
  private pendingClose: boolean = false
  private menuState: TrayMenuState = { isStart: false, mode: MODES[0] }
  private appliedMenuKey: string = ''

  constructor(context: common.UIAbilityContext) {
    this.context = context
  }

  attachMainWindow(mainWindow: window.Window, closeDecision: () => Promise<boolean>): void {
    this.mainWindow = mainWindow
    this.closeDecision = closeDecision
    try {
      mainWindow.on('windowWillClose', () => {
        return new Promise<boolean>((resolve: (prevent: boolean) => void) => {
          this.handleWillClose(resolve)
        })
      })
    } catch (err) {
      console.error(`register windowWillClose failed <= ${err.message ?? err}`)
    }
  }

  private handleWillClose(resolve: (prevent: boolean) => void): void {
    const decision = this.closeDecision
    if (this.pendingClose || !decision) {
      resolve(false)
      return
    }
    const timeout = new Promise<boolean>((settle: (prevent: boolean) => void) => {
      setTimeout(() => settle(false), CLOSE_DECISION_TIMEOUT_MS)
    })
    Promise.race([decision(), timeout]).then((prevent: boolean) => {
      if (prevent) {
        this.minimize()
      }
      resolve(prevent)
    }).catch(() => {
      resolve(false)
    })
  }

  show(): void {
    const mainWindow = this.mainWindow
    if (!mainWindow) {
      this.startMainWindow()
      return
    }
    mainWindow.restore().catch((err: Error) => {
      console.error(`restore window failed <= ${err.message ?? err}`)
      this.startMainWindow()
    })
  }

  private startMainWindow(): void {
    const want: Want = {
      bundleName: this.context.applicationInfo.name,
      abilityName: 'EntryAbility',
    }
    this.context.startAbility(want).catch((err: Error) => {
      console.error(`startAbility failed <= ${err.message ?? err}`)
    })
  }

  minimize(): void {
    this.mainWindow?.minimize().catch((err: Error) => {
      console.error(`minimize failed <= ${err.message ?? err}`)
    })
  }

  markPendingExit(): void {
    this.pendingClose = true
  }

  private title(name: string): string {
    try {
      return this.context.resourceManager.getStringByNameSync(`tray_${name}`)
    } catch (_err) {
      return name
    }
  }

  private notifyAction(menuCode: string): statusBarManager.StatusBarMenuAction {
    return {
      abilityName: 'EntryAbility',
      notifyOnly: true,
      menuCode: menuCode,
    }
  }

  private buildMenu(state: TrayMenuState): statusBarManager.StatusBarGroupMenu[] {
    const modes: statusBarManager.StatusBarSubMenuItem[] = MODES.map((mode: string): statusBarManager.StatusBarSubMenuItem => {
      return {
        subTitle: this.title(mode),
        menuAction: this.notifyAction(`${MENU_MODE}_${mode}`),
      }
    })
    const items: statusBarManager.StatusBarMenuItem[] = [
      {
        title: this.title(MENU_SHOW),
        menuAction: this.notifyAction(MENU_SHOW),
      },
      {
        title: this.title(state.isStart ? 'stop' : 'start'),
        menuAction: this.notifyAction(MENU_TOGGLE),
      },
      {
        title: this.title(MENU_MODE),
        subMenu: modes,
      },
      {
        title: this.title(MENU_EXIT),
        menuAction: this.notifyAction(MENU_EXIT),
      },
    ]
    return [items]
  }

  private async loadPixelMap(name: string): Promise<image.PixelMap | undefined> {
    let source: image.ImageSource | undefined
    try {
      const data = await this.context.resourceManager.getRawFileContent(name)
      source = image.createImageSource(data.buffer)
      return await source.createPixelMap()
    } catch (err) {
      console.error(`load tray icon ${name} failed <= ${err.message ?? err}`)
      return undefined
    } finally {
      source?.release().catch(() => {})
    }
  }

  async addToStatusBar(): Promise<void> {
    if (this.added) {
      return
    }
    if (canIUse('SystemCapability.PCService.StatusBarManager')) {
      try {
        const white = await this.loadPixelMap(TRAY_ICON_WHITE)
        const black = await this.loadPixelMap(TRAY_ICON_BLACK)
        if (!white || !black) {
          white?.release().catch(() => {})
          black?.release().catch(() => {})
          return
        }
        const item: statusBarManager.StatusBarItem = {
          icons: {
            white: white,
            black: black,
          },
        quickOperation: {
          abilityName: '',
          title: '',
          height: 1,
          moduleName: 'entry',
        },
          statusBarGroupMenu: this.buildMenu(this.menuState),
        }
        statusBarManager.addToStatusBar(this.context, item)
        this.added = true
        this.appliedMenuKey = JSON.stringify(this.menuState)
      } catch (err) {
        console.error(`addToStatusBar failed <= ${err.message ?? err}`)
      }
    }
  }

  updateMenu(state: TrayMenuState): void {
    this.menuState = state
    if (!this.added) {
      return
    }
    if (canIUse('SystemCapability.PCService.StatusBarManager')) {
      const key = JSON.stringify(state)
      if (key === this.appliedMenuKey) {
        return
      }
      this.appliedMenuKey = key
      try {
        statusBarManager.updateStatusBarMenu(this.context, this.buildMenu(state))
      } catch (err) {
        this.appliedMenuKey = ''
        console.error(`updateStatusBarMenu failed <= ${err.message ?? err}`)
      }
    }
  }

  listen(onAction: (action: string) => void): void {
    if (canIUse('SystemCapability.PCService.StatusBarManager')) {
      this.rightMenuHandler = (data: emitter.EventData) => {
        const menuCode = data.data ? data.data['menuCode'] as string : ''
        if (menuCode) {
          onAction(menuCode)
        }
      }
      this.iconClickHandler = (data: emitter.EventData) => {
        if (data.data && data.data['iconClickType'] === 'leftClick') {
          onAction(MENU_SHOW)
        }
      }
      try {
        statusBarManager.on('rightMenuClick', this.rightMenuHandler)
        statusBarManager.on('statusBarIconClick', this.iconClickHandler)
      } catch (err) {
        console.error(`listen statusBar events failed <= ${err.message ?? err}`)
      }
    }
  }

  unlisten(): void {
    if (canIUse('SystemCapability.PCService.StatusBarManager')) {
      try {
        if (this.rightMenuHandler) {
          statusBarManager.off('rightMenuClick', this.rightMenuHandler)
        }
        if (this.iconClickHandler) {
          statusBarManager.off('statusBarIconClick', this.iconClickHandler)
        }
      } catch (_err) {
      }
    }
    this.rightMenuHandler = undefined
    this.iconClickHandler = undefined
  }
}