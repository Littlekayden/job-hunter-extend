# Boss Hunter Extension

> BOSS 直聘 AI 自动投递助手 — 一键海投，智能招呼语

## 功能特性

- **岗位采集**：多城市/多关键词批量搜索采集岗位信息
- **AI筛选**：基于大模型对岗位进行智能匹配打分
- **AI招呼语**：自动生成个性化打招呼语
- **自动投递**：自动点击"立即沟通"并发送招呼语+简历
- **智能补发**：自动检测漏发并补发

## 技术栈

- **框架**：Chrome Extension Manifest V3
- **语言**：JavaScript (ES6+)
- **存储**：Chrome Storage API + IndexedDB
- **AI服务**：OpenAI-compatible API

## 安装说明

### 开发模式安装

1. 下载项目到本地
2. 打开 Edge/Chrome 浏览器
3. 进入扩展管理页面 (`edge://extensions/` 或 `chrome://extensions/`)
4. 开启"开发者模式"
5. 点击"加载已解压的扩展程序"，选择项目目录

### 脚本安装

运行 PowerShell 脚本快速加载：

```powershell
.\install-edge.ps1
```

## 项目结构

```
boss-hunter-extension/
├── _locales/           # 国际化资源
├── icons/             # 扩展图标
├── src/
│   ├── background/    # Service Worker (消息中枢)
│   ├── content/       # Content Script (页面交互)
│   ├── db/            # IndexedDB 数据库
│   ├── options/       # 选项页面
│   ├── popup/         # 弹窗页面
│   └── shared/        # 共享工具模块
├── manifest.json      # 扩展配置
├── install-edge.ps1   # Edge安装脚本
└── TECHNICAL_ANALYSIS.md  # 技术分析文档
```

## 使用说明

1. **配置 AI API Key**：点击扩展图标 → 设置 → 填入 API Key
2. **上传简历**：点击扩展图标 → 设置 → 上传简历图片
3. **采集岗位**：在 BOSS 直聘搜索页 → 点击"开始采集"
4. **AI筛选**：采集完成后 → 点击"AI筛选"
5. **生成招呼语**：点击"生成招呼语"
6. **开始投递**：点击"开始发送"

## 核心投递流程

### v6 发送架构

1. **Stage 1 - 批量提取**：搜索页批量提取HR信息，点击"立即沟通"建联
2. **Stage 2 - 并行发送**：3个Worker并行发送招呼语和简历图片
3. **Stage 3 - 智能补发**：核对服务器历史，对漏发进行补发

## BOSS直聘反爬机制应对

| 反爬机制 | 应对策略 |
|---------|---------|
| 鼠标事件序列检测 | 模拟完整 mousedown→mouseup→click 序列 |
| WebSocket限制 | 补发阶段关闭Worker，单连接安静环境执行 |
| 请求频率限制 | 随机间隔2-4秒 |
| 图片上传验证 | 双重验证(status-delivery + CDN URL) |
| 发送状态验证 | 轮询检查 .message-status class |
| 验证码 | 检测后暂停发送，等待用户处理 |

## 注意事项

> ⚠️ **重要提示**：当前版本已禁用投递功能，只允许采集岗位。如需启用投递，请参考 [TECHNICAL_ANALYSIS.md](TECHNICAL_ANALYSIS.md) 中的改进建议。

## 技术分析

详细技术分析请参考 [TECHNICAL_ANALYSIS.md](TECHNICAL_ANALYSIS.md)

## 许可证

MIT License
