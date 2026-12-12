import EntryAbility from './EntryAbility'

export default class MainUiAbility extends EntryAbility {
  protected isDesktopLauncher(): boolean {
    return false
  }
}
