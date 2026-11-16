import { Runloop } from './Runloop';
import { TenEnv } from './TenEnv';
import { TenExtension } from './Extension';
import { TenMessage, TenMsgType } from './TenMessage';
import { PipelinePacket } from './PipelinePacket';

/** 图定义：纯数据，不带运行时状态。 */
export class NodeDef {
  name: string;
  addon: string;
  group: string;
  props: Record<string, Object>;

  constructor(name: string, addon: string, group: string, props: Record<string, Object>) {
    this.name = name;
    this.addon = addon;
    this.group = group;
    this.props = props;
  }
}

export class RouteRule {
  /** 消息名；空串表示匹配该类型下所有消息。 */
  name: string;
  dests: Array<string>;

  constructor(name: string, dests: Array<string>) {
    this.name = name;
    this.dests = dests;
  }
}

export class ConnectionDef {
  extension: string;
  cmd: Array<RouteRule>;
  data: Array<RouteRule>;
  audio: Array<RouteRule>;

  constructor(extension: string, cmd: Array<RouteRule>, data: Array<RouteRule>, audio: Array<RouteRule>) {
    this.extension = extension;
    this.cmd = cmd;
    this.data = data;
    this.audio = audio;
  }
}

/**
 * 数据面连接：src 扩展产出的 packet 直接同步推给 dests。
 * 与 control 面的 connections 分开——消息管控制，packet 管数据。
 */
export class PacketLink {
  src: string;
  dests: Array<string>;

  constructor(src: string, dests: Array<string>) {
    this.src = src;
    this.dests = dests;
  }
}

export class GraphDef {
  name: string;
  nodes: Array<NodeDef>;
  connections: Array<ConnectionDef>;
  packetLinks: Array<PacketLink>;

  constructor(name: string, nodes: Array<NodeDef>, connections: Array<ConnectionDef>,
    packetLinks: Array<PacketLink>) {
    this.name = name;
    this.nodes = nodes;
    this.connections = connections;
    this.packetLinks = packetLinks;
  }
}

/** addon 名字 → 扩展实例。编译期静态注册，对应端侧不能动态下发代码的约束。 */
export type ExtensionFactory = (addon: string, name: string, props: Record<string, Object>) => TenExtension | null;

/**
 * 图运行时：对齐 ten4j 的 Engine。
 *
 * - 每个 extension_group 一条 Runloop，组内串行、组间并行；
 * - connections 编译成每个节点的出站路由表，节点自己不知道目的地；
 * - 消息一律回到源节点 Runloop 再由图分发，保证顺序。
 */
export class GraphRuntime {
  private readonly def: GraphDef;
  private readonly factory: ExtensionFactory;

  private runloops: Map<string, Runloop> = new Map();
  private extensions: Map<string, TenExtension> = new Map();
  private envs: Map<string, TenEnv> = new Map();
  private routes: Map<string, ConnectionDef> = new Map();
  private packetLinks: Map<string, Array<string>> = new Map();
  private started: boolean = false;

  private routed: number = 0;
  private dropped: number = 0;

  constructor(def: GraphDef, factory: ExtensionFactory) {
    this.def = def;
    this.factory = factory;
  }

  get isStarted(): boolean {
    return this.started;
  }

  get routedCount(): number {
    return this.routed;
  }

  get droppedCount(): number {
    return this.dropped;
  }

  start(): boolean {
    if (this.started) {
      return true;
    }

    for (const node of this.def.nodes) {
      if (!this.runloops.has(node.group)) {
        this.runloops.set(node.group, new Runloop(node.group));
      }
    }

    for (const node of this.def.nodes) {
      const ext: TenExtension | null = this.factory(node.addon, node.name, node.props);
      if (ext === null) {
        console.error(`[Graph:${this.def.name}] addon not registered: ${node.addon}`);
        continue;
      }
      const runloop: Runloop | undefined = this.runloops.get(node.group);
      if (runloop === undefined) {
        console.error(`[Graph:${this.def.name}] runloop missing for group ${node.group}`);
        continue;
      }
      const env: TenEnv = new TenEnv(node.name, runloop, (msg: TenMessage) => {
        this.route(msg);
      }, (from: string, packet: PipelinePacket) => {
        this.deliverPacket(from, packet);
      });
      this.extensions.set(node.name, ext);
      this.envs.set(node.name, env);
    }

    for (const conn of this.def.connections) {
      this.routes.set(conn.extension, conn);
    }

    for (const link of this.def.packetLinks) {
      this.packetLinks.set(link.src, link.dests);
    }

    this.extensions.forEach((ext: TenExtension, name: string) => {
      const env: TenEnv | undefined = this.envs.get(name);
      if (env === undefined) {
        return;
      }
      env.postTask(() => {
        ext.onConfigure(env);
        ext.onInit(env);
        ext.onStart(env);
        console.info(`[Graph:${this.def.name}] extension started: ${name}`);
      });
    });

    this.started = true;
    console.info(`[Graph:${this.def.name}] started, nodes=${this.extensions.size}, groups=${this.runloops.size}`);
    return true;
  }

  stop(): void {
    if (!this.started) {
      return;
    }
    this.extensions.forEach((ext: TenExtension, name: string) => {
      const env: TenEnv | undefined = this.envs.get(name);
      if (env === undefined) {
        return;
      }
      env.postTask(() => {
        ext.onStop(env);
        ext.onDeinit(env);
      });
    });
    this.runloops.forEach((runloop: Runloop) => {
      runloop.shutdown();
    });
    this.started = false;
    console.info(`[Graph:${this.def.name}] stopped`);
  }

  /** 外部入口：UI、音频采集、ASR 事件都从这里进图。 */
  post(msg: TenMessage): void {
    if (!this.started) {
      console.warn(`[Graph:${this.def.name}] not started, message dropped: ${msg.type}/${msg.name}`);
      return;
    }
    const dests: Array<string> = this.resolveDestinations(msg);
    if (dests.length === 0) {
      this.dropped++;
      console.warn(`[Graph:${this.def.name}] no route: src=${msg.srcExtension} type=${msg.type} name=${msg.name}`);
      return;
    }
    msg.destExtensions = dests;
    this.routed++;
    console.info(`[Graph:${this.def.name}] route ${msg.type}/${msg.name} ${msg.srcExtension} -> ${dests.join(',')}`);
    for (const dest of dests) {
      const env: TenEnv | undefined = this.envs.get(dest);
      if (env === undefined) {
        this.dropped++;
        console.warn(`[Graph:${this.def.name}] dest not loaded: ${dest}`);
        continue;
      }
      env.runloop.postTask(() => {
        this.deliver(dest, msg);
      });
    }
  }

  /** 从图外直接发给某个扩展（例如 UI 发 on_user_joined）。 */
  postTo(srcExtension: string, destExtension: string, msg: TenMessage): void {
    msg.srcExtension = srcExtension;
    const env: TenEnv | undefined = this.envs.get(destExtension);
    if (env === undefined) {
      console.warn(`[Graph:${this.def.name}] postTo missing dest: ${destExtension}`);
      return;
    }
    env.runloop.postTask(() => {
      this.deliver(destExtension, msg);
    });
  }

  getEnv(name: string): TenEnv | undefined {
    return this.envs.get(name);
  }

  /**
   * 数据面：同步投递，不经过 runloop、不构造消息。
   * 一帧的代价 = 一次 Map 查找 + 一次数组遍历 + 直接方法调用。
   */
  private deliverPacket(from: string, packet: PipelinePacket): void {
    const dests: Array<string> | undefined = this.packetLinks.get(from);
    if (dests === undefined) {
      return;
    }
    for (const dest of dests) {
      const ext: TenExtension | undefined = this.extensions.get(dest);
      const env: TenEnv | undefined = this.envs.get(dest);
      if (ext === undefined || env === undefined) {
        continue;
      }
      ext.onPacket(env, from, packet);
    }
  }

  private resolveDestinations(msg: TenMessage): Array<string> {
    // 显式目的地优先：命令结果要回到发起方，不可能靠静态路由规则表达
    if (msg.destExtensions.length > 0) {
      return msg.destExtensions;
    }

    const conn: ConnectionDef | undefined = this.routes.get(msg.srcExtension);
    if (conn === undefined) {
      return [];
    }

    let rules: Array<RouteRule>;
    if (msg.type === TenMsgType.CMD || msg.type === TenMsgType.CMD_RESULT) {
      rules = conn.cmd;
    } else if (msg.type === TenMsgType.DATA) {
      rules = conn.data;
    } else {
      rules = conn.audio;
    }

    const dests: Array<string> = [];
    for (const rule of rules) {
      const matched: boolean = rule.name.length === 0 || rule.name === msg.name;
      if (!matched) {
        continue;
      }
      for (const dest of rule.dests) {
        if (!dests.includes(dest)) {
          dests.push(dest);
        }
      }
    }
    return dests;
  }

  private deliver(dest: string, msg: TenMessage): void {
    const ext: TenExtension | undefined = this.extensions.get(dest);
    const env: TenEnv | undefined = this.envs.get(dest);
    if (ext === undefined || env === undefined) {
      this.dropped++;
      return;
    }
    if (msg.type === TenMsgType.CMD || msg.type === TenMsgType.CMD_RESULT) {
      ext.onCmd(env, msg);
    } else if (msg.type === TenMsgType.DATA) {
      ext.onData(env, msg);
    } else if (msg.audioFrame !== null) {
      ext.onAudioFrame(env, msg.audioFrame);
    }
  }

  /** 把消息交给图：源扩展发出后由 graph 决定目的地。 */
  private route(msg: TenMessage): void {
    this.post(msg);
  }
}
