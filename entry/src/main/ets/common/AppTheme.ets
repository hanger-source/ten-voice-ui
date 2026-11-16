/**
 * 视觉令牌：对齐 ten-chat-websocket-demo 的 Tailwind / shadcn 配色。
 * 只放颜色与尺寸，不放业务逻辑。
 */
export class AppTheme {
  // 背景
  static readonly BG_FROM: string = '#EFF6FF';
  static readonly BG_TO: string = '#FDF2F8';
  static readonly PAGE_BG: string = '#F9FAFB';

  // 卡片
  static readonly CARD: string = '#FFFFFF';
  static readonly BORDER: string = '#E5E7EB';
  static readonly RADIUS_CARD: number = 16;

  // 文字
  static readonly TEXT_PRIMARY: string = '#1F2937';
  static readonly TEXT_SECONDARY: string = '#6B7280';
  static readonly TEXT_TERTIARY: string = '#9CA3AF';
  static readonly TEXT_ON_DARK: string = '#FFFFFF';

  // 品牌色
  static readonly ACCENT: string = '#635BFF';
  static readonly ACCENT_SOFT: string = '#EEF0FF';
  static readonly DANGER: string = '#EF4444';
  static readonly SUCCESS: string = '#22C55E';

  // 标题渐变（blue-600 → purple-500 → pink-500）
  static readonly TITLE_COLORS: string[] = ['#2563EB', '#A855F7', '#EC4899'];

  // 气泡
  static readonly SOFT_PINK: string = '#FFF5FA';
  static readonly BUBBLE_AI: string = AppTheme.SOFT_PINK;
  static readonly BUBBLE_USER: string = '#635BFF';
  static readonly WAVE_VISIBILITY_THRESHOLD: number = 0.06;

  // 声波曲线（粉 → 紫 → 蓝），对齐 siriwave 的 curveDefinition
  static readonly WAVE_COLORS: string[] = ['#FF69B4', '#C084FC', '#6366F1', '#38BDF8'];
}
