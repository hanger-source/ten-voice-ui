import { SceneOption } from './ChatTypes';

/**
 * 场景 → 图配置。
 *
 * 每个场景对应 rawfile 里的一张图 JSON：拓扑可以不同，节点属性（提示词、语种、语速）也不同。
 * 新增场景只需要加一张图 + 这里加一行，不动运行时代码。
 */
export function graphPathForScene(sceneId: string): string {
  if (sceneId === 'english') {
    return 'graph/voice_english.json';
  }
  if (sceneId === 'service') {
    return 'graph/voice_service.json';
  }
  return 'graph/voice.json';
}

/** 场景标题查询（用于通话页头部）。 */
export function sceneTitleForId(sceneId: string): string {
  const found: SceneOption | undefined = undefined;
  if (sceneId === 'english') {
    return '英语陪练';
  }
  if (sceneId === 'service') {
    return '智能客服';
  }
  return 'AI 助手';
}
