@Entry
@Component
struct Launcher {
  build() {
    Column()
      .width('100%')
      .height('100%')
      .backgroundColor($r('app.color.start_window_background'))
  }
}
