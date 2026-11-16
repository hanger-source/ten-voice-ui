/**
 * 展示层的数据模型。这里不承载传输协议，只表达界面需要的事实。
 */

export enum ChatRole {
  USER = 'user',
  AI = 'ai',
  SYSTEM = 'system'
}

@Observed
export class ChatMessage {
  id: string;
  role: ChatRole;
  text: string;
  streaming: boolean;

  constructor(id: string, role: ChatRole, text: string, streaming: boolean) {
    this.id = id;
    this.role = role;
    this.text = text;
    this.streaming = streaming;
  }
}

export class SceneOption {
  id: string;
  title: string;
  subtitle: string;
  badge: string;
  from: string;
  to: string;

  constructor(id: string, title: string, subtitle: string, badge: string, from: string, to: string) {
    this.id = id;
    this.title = title;
    this.subtitle = subtitle;
    this.badge = badge;
    this.from = from;
    this.to = to;
  }
}

export const SCENES: SceneOption[] = [
  new SceneOption('assistant', 'AI 助手', '日常问答 · 实时打断', '通用', '#60A5FA', '#A78BFA'),
  new SceneOption('english', '英语陪练', '口语对练 · 即时纠音', '学习', '#34D399', '#22D3EE'),
  new SceneOption('service', '智能客服', '业务咨询 · 工单流转', '业务', '#F472B6', '#FB923C')
];
