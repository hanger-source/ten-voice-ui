import { common } from '@kit.AbilityKit';

import { TenTool } from './ToolRegistry';

/** 工具工厂：按需创建，允许依赖 context。 */
export type ToolFactory = (context: common.UIAbilityContext | null) => TenTool;

/**
 * 工具目录：工具的唯一注册处。
 *
 * 节点不再自己 new 工具——图配置里声明需要哪些工具名，
 * 由目录按名字创建。新增工具 = 注册进目录 + 在图的节点属性里写名字。
 */
export class ToolCatalog {
  private static factories: Map<string, ToolFactory> = new Map<string, ToolFactory>();

  static register(name: string, factory: ToolFactory): void {
    ToolCatalog.factories.set(name, factory);
  }

  static has(name: string): boolean {
    return ToolCatalog.factories.has(name);
  }

  /** 按配置里的名字列表创建工具实例，未知名字跳过并告警。 */
  static create(names: Array<string>, context: common.UIAbilityContext | null): Array<TenTool> {
    const out: Array<TenTool> = [];
    for (const name of names) {
      const factory: ToolFactory | undefined = ToolCatalog.factories.get(name);
      if (factory === undefined) {
        console.warn(`[ToolCatalog] unknown tool: ${name}`);
        continue;
      }
      out.push(factory(context));
    }
    return out;
  }

  /** Pi Agent 的全量能力：目录里注册的所有工具。 */
  static all(context: common.UIAbilityContext | null): Array<TenTool> {
    const out: Array<TenTool> = [];
    ToolCatalog.factories.forEach((factory: ToolFactory) => {
      out.push(factory(context));
    });
    return out;
  }

  static names(): Array<string> {
    const out: Array<string> = [];
    ToolCatalog.factories.forEach((factory: ToolFactory, name: string) => {
      out.push(name);
    });
    return out;
  }
}
