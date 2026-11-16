import { batteryInfo } from '@kit.BasicServicesKit';
import { connection } from '@kit.NetworkKit';

import { TenTool } from '../../core/ToolRegistry';

/**
 * 设备状态工具：电量、充电、网络。
 * 只读、无权限要求，Agent 可以直接调。
 */
export class DeviceStatusTool implements TenTool {
  readonly name: string = 'get_device_status';
  readonly description: string =
    '查询手机当前状态：电量百分比、是否在充电、网络是否连通。' +
    '用户问"手机还有多少电""有没有网"时调用。';
  readonly keywords: Array<string> = ['电量', '电池', '充电', '网络', '手机状态', '存储'];
  readonly parameters: Record<string, Object> = DeviceStatusTool.buildParameters();

  private static buildParameters(): Record<string, Object> {
    const properties: Record<string, Object> = {};
    const required: Array<string> = [];
    const params: Record<string, Object> = {};
    params['type'] = 'object';
    params['properties'] = properties;
    params['required'] = required;
    return params;
  }

  async execute(args: Record<string, Object>): Promise<string> {
    const parts: Array<string> = [];

    try {
      const soc: number = batteryInfo.batterySOC;
      parts.push(`电量 ${soc}%`);
      const charging: number = batteryInfo.chargingStatus;
      if (charging === batteryInfo.BatteryChargeState.ENABLE) {
        parts.push('正在充电');
      }
    } catch (err) {
      console.warn(`[DeviceStatus] battery failed: ${JSON.stringify(err)}`);
    }

    try {
      const net: connection.NetHandle = await connection.getDefaultNet();
      const hasNet: boolean = net !== undefined && net !== null && net.netId !== 0;
      parts.push(hasNet ? '网络已连接' : '当前没有网络');
    } catch (err) {
      console.warn(`[DeviceStatus] network failed: ${JSON.stringify(err)}`);
    }

    if (parts.length === 0) {
      return '查不到设备状态';
    }
    return parts.join('，');
  }
}
