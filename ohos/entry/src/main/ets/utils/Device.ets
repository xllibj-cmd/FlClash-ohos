import { deviceInfo } from '@kit.BasicServicesKit'

export function isDesktopDevice(): boolean {
  return deviceInfo.deviceType === '2in1'
}
