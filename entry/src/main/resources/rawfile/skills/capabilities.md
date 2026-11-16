# Pi Agent 能力清单

所有能力都通过脚本里的 native 函数调用，不再有单独的工具。
脚本用 `return` 返回结果，结果会被念给用户。

## 可用的 native 函数

- `native.now()`：当前 Unix 秒数（乘 1000 是毫秒）
- `native.battery()`：电量百分比，0-100 的整数
- `native.charging()`：是否在充电，返回 true/false
- `native.fs.write(name, content)`：把内容写进应用目录的文件，返回 "ok"
- `native.fs.read(name)`：读回文件内容，不存在返回 "ERR: not found"
- `native.fs.list()`：列出应用目录里的文件名，逗号分隔

## 可以组合出来的复杂能力

- 计算、统计、格式转换：纯 JS（Math / JSON / 字符串方法）
- 判断后再行动：例如"电量低于 20% 就记一笔"
- 长期记录：读写文件保存和读取笔记
- 多步流程：脚本里自己写循环和条件

## 明确做不到的事

- 发短信、打电话（受限权限）
- 定闹钟/提醒（只有 ArkTS 接口，脚本调不到）
- 访问系统文件或执行系统命令
- 联网请求（脚本环境没有网络）
