import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';

import { ConnectionDef, GraphDef, NodeDef, PacketLink, RouteRule } from './GraphRuntime';

/**
 * 图加载器：把 JSON 配置解析成 GraphDef。
 *
 * 对齐 ten4j 的 GraphLoader——图的拓扑、节点属性、消息路由、数据面连接
 * 全部是数据，改拓扑只改 JSON，不动代码。
 */
export class GraphLoader {
  static loadFromRawfile(context: common.UIAbilityContext, path: string): GraphDef {
    const bytes: Uint8Array = context.resourceManager.getRawFileContentSync(path);
    const decoder: util.TextDecoder = util.TextDecoder.create('utf-8');
    const json: string = decoder.decodeToString(bytes);
    return GraphLoader.loadFromJson(json);
  }

  static loadFromJson(json: string): GraphDef {
    const root: Record<string, Object> = JSON.parse(json) as Record<string, Object>;

    const nameValue: Object | undefined = root['name'];
    const name: string = typeof nameValue === 'string' ? nameValue : 'graph';

    return new GraphDef(name,
      GraphLoader.parseNodes(root['nodes']),
      GraphLoader.parseConnections(root['connections']),
      GraphLoader.parsePacketLinks(root['packet_links']));
  }

  private static parseNodes(value: Object | undefined): Array<NodeDef> {
    const nodes: Array<NodeDef> = [];
    if (!(value instanceof Array)) {
      return nodes;
    }
    for (const item of value as Array<Object>) {
      if (!(item instanceof Object)) {
        continue;
      }
      const node: Record<string, Object> = item as Record<string, Object>;
      const name: string = GraphLoader.str(node['name'], '');
      const addon: string = GraphLoader.str(node['addon'], '');
      if (name.length === 0 || addon.length === 0) {
        console.error(`[GraphLoader] node missing name/addon: ${JSON.stringify(node)}`);
        continue;
      }
      const group: string = GraphLoader.str(node['group'], name);
      nodes.push(new NodeDef(name, addon, group, GraphLoader.props(node['property'])));
    }
    return nodes;
  }

  private static parseConnections(value: Object | undefined): Array<ConnectionDef> {
    const connections: Array<ConnectionDef> = [];
    if (!(value instanceof Array)) {
      return connections;
    }
    for (const item of value as Array<Object>) {
      if (!(item instanceof Object)) {
        continue;
      }
      const conn: Record<string, Object> = item as Record<string, Object>;
      const extension: string = GraphLoader.str(conn['extension'], '');
      if (extension.length === 0) {
        continue;
      }
      connections.push(new ConnectionDef(
        extension,
        GraphLoader.parseRules(conn['cmd']),
        GraphLoader.parseRules(conn['data']),
        GraphLoader.parseRules(conn['audio'])
      ));
    }
    return connections;
  }

  private static parseRules(value: Object | undefined): Array<RouteRule> {
    const rules: Array<RouteRule> = [];
    if (!(value instanceof Array)) {
      return rules;
    }
    for (const item of value as Array<Object>) {
      const rule: Record<string, Object> = item as Record<string, Object>;
      const ruleName: string = GraphLoader.str(rule['name'], '');
      const dests: Array<string> = GraphLoader.strArray(rule['dest']);
      if (dests.length > 0) {
        rules.push(new RouteRule(ruleName, dests));
      }
    }
    return rules;
  }

  private static parsePacketLinks(value: Object | undefined): Array<PacketLink> {
    const links: Array<PacketLink> = [];
    if (!(value instanceof Array)) {
      return links;
    }
    for (const item of value as Array<Object>) {
      const link: Record<string, Object> = item as Record<string, Object>;
      const src: string = GraphLoader.str(link['src'], '');
      const dests: Array<string> = GraphLoader.strArray(link['dest']);
      if (src.length > 0 && dests.length > 0) {
        links.push(new PacketLink(src, dests));
      }
    }
    return links;
  }

  private static props(value: Object | undefined): Record<string, Object> {
    if (value === undefined || !(value instanceof Object)) {
      return {};
    }
    return value as Record<string, Object>;
  }

  private static str(value: Object | undefined, fallback: string): string {
    return typeof value === 'string' ? value : fallback;
  }

  private static strArray(value: Object | undefined): Array<string> {
    const out: Array<string> = [];
    if (!(value instanceof Array)) {
      return out;
    }
    for (const item of value as Array<Object>) {
      if (typeof item === 'string') {
        out.push(item);
      }
    }
    return out;
  }
}
