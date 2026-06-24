# Boss Hunter Extension 技术分析文档

> 项目地址: https://github.com/QiJi11/boss-hunter-extension
> 分析版本: v1.2.2
> 分析日期: 2026-06-24

---

## 目录

- [1. 项目概览](#1-项目概览)
- [2. 架构设计](#2-架构设计)
- [3. 核心投递流程](#3-核心投递流程)
- [4. BOSS直聘反爬机制分析](#4-boss直聘反爬机制分析)
- [5. 不能投递的原因分析](#5-不能投递的原因分析)
- [6. 代码质量评估](#6-代码质量评估)
- [7. 改进建议](#7-改进建议)

---

## 1. 项目概览

### 1.1 项目定位

Boss Hunter 是一款基于 **Chrome Extension Manifest V3** 的 BOSS 直聘 AI 自动投递助手，核心功能包括：

| 功能模块 | 描述 |
|---------|------|
| 岗位采集 | 多城市/多关键词批量搜索采集岗位信息 |
| AI筛选 | 基于大模型对岗位进行智能匹配打分 |
| AI招呼语 | 自动生成个性化打招呼语 |
| 自动投递 | 自动点击"立即沟通"并发送招呼语+简历 |
| 智能补发 | 自动检测漏发并补发 |

### 1.2 技术栈

| 层级 | 技术 |
|------|------|
| 框架 | Chrome Extension Manifest V3 |
| 语言 | JavaScript (ES6+) |
| 存储 | Chrome Storage API + IndexedDB |
| AI服务 | OpenAI-compatible API |
| UI | HTML5 + CSS3 + JavaScript |

### 1.3 项目结构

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
└── install-edge.ps1   # Edge安装脚本
```

---

## 2. 架构设计

### 2.1 三层架构

```
┌─────────────────────────────────────────────────────────┐
│                      UI Layer                           │
│  ┌──────────┐  ┌──────────┐  ┌──────────────┐         │
│  │  Popup   │  │ Options  │  │  Side Panel  │         │
│  └────┬─────┘  └────┬─────┘  └──────┬───────┘         │
└───────│──────────────│───────────────│──────────────────┘
        │              │               │
        ▼              ▼               ▼
┌─────────────────────────────────────────────────────────┐
│                   Background Layer                      │
│              ┌──────────────────────┐                   │
│              │   Service Worker     │                   │
│              │  • 状态管理           │                   │
│              │  • AI调用             │                   │
│              │  • 发送协调           │                   │
│              │  • 消息路由           │                   │
│              └──────────┬───────────┘                   │
└─────────────────────────│───────────────────────────────┘
                          │
                          ▼
┌─────────────────────────────────────────────────────────┐
│                   Content Layer                         │
│  ┌─────────────────┐  ┌──────────────────────────┐     │
│  │  JobCollector   │  │      JobSender           │     │
│  │  • 岗位采集     │  │  • 打招呼语发送         │     │
│  │  • 无限滚动     │  │  • 简历图片发送         │     │
│  │  • 标签聚类     │  │  • 验证码检测           │     │
│  └─────────────────┘  │  • 投递状态确认         │     │
│  ┌─────────────────┐  │  • 失败重试             │     │
│  │  JobClicker     │  └──────────────────────────┘     │
│  │  • 点击岗位卡片 │  ┌──────────────────────────┐     │
│  │  • 点击立即沟通 │  │      ChatMonitor        │     │
│  │  • 提取HR信息   │  │  • HR消息监听           │     │
│  │  • 关闭弹窗     │  │  • 关键词触发自动回复    │     │
│  └─────────────────┘  └──────────────────────────┘     │
└─────────────────────────────────────────────────────────┘
```

### 2.2 通信机制

项目采用 **Chrome Runtime Message API** 进行各层间通信：

| 方向 | 消息类型 | 用途 |
|------|---------|------|
| UI → SW | START_COLLECT, START_SEND | 启动采集/发送任务 |
| CS → SW | JOBS_COLLECTED, SEND_PROGRESS | 上报进度 |
| SW → CS | DO_COLLECT, DO_SEND | 下发执行命令 |
| SW → UI | STATE_UPDATE, ERROR | 状态同步 |

### 2.3 状态管理

状态持久化策略：

```javascript
// service-worker.js 中的状态对象
let state = {
  phase: 'idle',           // idle, collecting, ready, sending, review, captcha_paused
  jobs: [],               // 采集的岗位列表
  greetings: {},          // AI生成的招呼语
  sendQueueV6: [],        // 发送队列
  sendProgress: {},       // 发送进度
  sendResults: [],        // 发送结果
  // ... 其他状态
};
```

状态持久化通过 `persistState()` 实现，每 500ms 防抖写入 Chrome Storage。

---

## 3. 核心投递流程

### 3.1 v6 发送架构（当前版本）

v6 架构采用 **三阶段发送模式**：

```
┌─────────────────┐     ┌─────────────────┐     ┌─────────────────┐
│   Stage 1       │ ──→ │   Stage 2       │ ──→ │   Stage 3       │
│  批量提取       │     │  并行发送       │     │  智能补发       │
├─────────────────┤     ├─────────────────┤     ├─────────────────┤
│ • 搜索页提取HR  │     │ • 3 Worker并行  │     │ • 核对服务器历史│
│ • 点击立即沟通  │     │ • 发送招呼语    │     │ • 缺啥补啥      │
│ • 关闭弹窗      │     │ • 发送简历图片  │     │ • 防双发        │
│ • 收集建联结果  │     │ • 确认投递状态  │     │ • 安静环境执行  │
└─────────────────┘     └─────────────────┘     └─────────────────┘
```

### 3.2 Stage 1：批量提取

核心代码位于 `content.js` 的 `clickImmediateChat` 函数：

```javascript
// 步骤1: 找到岗位卡片
var card = this.findCardByLink(jobLink);

// 步骤2: 点击卡片，提取HR信息
card.click();
var bossInfo = document.querySelector('.job-boss-info');
var hrName = ...;
var hrCompany = ...;

// 步骤3: HR活跃筛选（可选）
var _act = parseHrActivity(...);
if (!passActivityFilter(hrActiveFilter, _act)) {
  return { success: false, skipped: true };
}

// 步骤4: 点击"立即沟通"（完整鼠标事件序列）
chatBtn.dispatchEvent(new MouseEvent('mousedown', _mOpts));
chatBtn.dispatchEvent(new MouseEvent('mouseup', _mOpts));
chatBtn.dispatchEvent(new MouseEvent('click', _mOpts));

// 步骤5: 关闭弹窗
await this._closeGreetDialog();
```

### 3.3 Stage 2：并行发送

使用 **3个 Worker Tab** 并行发送，每个 Worker 独立完成：

```javascript
// job-sender.js 发送流程
async sendSingle(greeting, jobId, imgOpts, textOpts) {
  // 1. 发送文字招呼语
  var textResult = await this.sendText(greeting, textOpts);
  
  // 2. 发送简历图片
  var imgRet = await this._sendResumeImages(jobId, imgOpts);
  
  // 3. 检测验证码
  const captcha = detectCaptcha();
  if (captcha.detected) {
    return { success: false, error: 'captcha' };
  }
  
  return { success: true };
}
```

### 3.4 Stage 3：智能补发

补发阶段在 **单连接安静环境** 下执行：

```javascript
// 关闭所有Worker窗口
await teardownWorkerWindows();
await sleep(3000);  // 给服务器登记连接关闭时间

// 重进对话，核对服务器历史
async repairSingle(greeting, jobId, imgOpts, textOpts) {
  // 1. 核对服务器历史（真相源）
  var hadText = this.hasTextInHistory(greeting);
  var hadImage = this.hasImageInHistory();
  
  // 2. 缺啥补啥
  if (!hadText && greeting) {
    await this.sendText(greeting, textOpts);
  }
  if (!hadImage) {
    await this._sendResumeImages(jobId, imgOpts);
  }
  
  return { complete: textOk && imageOk };
}
```

---

## 4. BOSS直聘反爬机制分析

### 4.1 反爬机制全景

| 机制类型 | 具体手段 | 代码应对策略 |
|---------|---------|-------------|
| **鼠标事件检测** | 监听完整 mousedown→mouseup→click 序列 | 模拟完整事件链 |
| **WebSocket限制** | 多连接可能被kick | 补发阶段关闭Worker |
| **请求频率限制** | 高频请求触发限流 | 随机间隔2-4秒 |
| **图片上传验证** | 乐观UI，需验证CDN URL | 双重验证(status-delivery + CDN) |
| **发送状态验证** | 需检查.message-status class | 轮询验证投递状态 |
| **导航劫持** | 同HR新岗位整页跳转 | 恢复环重发剩余队列 |
| **Vue状态污染** | 错误关闭弹窗污染状态 | 优先走Vue close handler |
| **验证码** | Geetest/滑块验证 | 检测后暂停发送 |

### 4.2 鼠标事件序列检测

**核心发现**：

> 2026-05-25 实测根因：单独 chatBtn.click() 只触发 dapCommon 上报，不触发 friend/add.json
> → BOSS Vue add friend handler 监 mousedown+mouseup+click 完整序列；单 click 事件不足
> → 改为完整鼠标序列（osascript inject 3连点实测 3/3 add.json 全发出）

```javascript
var _mOpts = { bubbles: true, cancelable: true, view: window, button: 0 };
chatBtn.dispatchEvent(new MouseEvent('mousedown', _mOpts));
chatBtn.dispatchEvent(new MouseEvent('mouseup', _mOpts));
chatBtn.dispatchEvent(new MouseEvent('click', _mOpts));
```

### 4.3 WebSocket风暴问题

**问题描述**：多Worker并行发送时，WebSocket连接竞争导致消息帧丢失。

**解决方案**：

```javascript
// Worker阶段：激进超时，快速fail-fast转补发
{timeoutMs: 3000, maxAttempts: 1}

// 补发阶段：单连接安静环境
await teardownWorkerWindows();
await sleep(3000);
await runRepairV6();
```

### 4.4 图片上传双重验证

**问题描述**：BOSS直聘采用乐观UI，图片消息会立即显示`blob:`占位符，但实际可能上传失败。

**解决方案**：

```javascript
// 必须满足两个条件才算真正送达：
// 1. <img> src 是 BOSS CDN URL
// 2. .message-status 包含 status-delivery

if (img.src.indexOf('https://imgaz.bosszhipin.com/') === 0) {
  seen = 'cdn';
  if (st && st.className.indexOf('status-delivery') >= 0) {
    return { status: 'delivery', seen: 'cdn' };
  }
}
```

### 4.5 发送状态验证

**验证信号**：

| Class | 含义 |
|-------|------|
| `status-delivery` | 服务器已确认（真成功） |
| `status-loading` | 发送中 |
| `status-error` | 失败 |

### 4.6 导航劫持应对（陷阱 #39）

**问题描述**：同HR新岗位点击"立即沟通"时，BOSS可能将搜索页整页跳转到聊天页，导致Content Script死亡。

**解决方案**：

1. 点击前上报 `beforeClick` 进度（带HR信息）
2. 消息页CS检测到跳转后点击确认弹窗
3. 恢复环重发剩余队列

```javascript
// 预判：按钮文本含"继续沟通"=该HR此前已沟通过
if (chatBtnTxt.indexOf('继续沟通') >= 0) {
  return { success: true, hrName, hrCompany, alreadyChatted: true };
}
```

### 4.7 Vue状态污染防护

**问题描述**：直接使用`.remove()`关闭弹窗会污染Vue内部业务状态。

**解决方案**：

```javascript
// Step 1: 优先 .icon-close.click() 走Vue close handler
var closers = document.querySelectorAll('.icon-close');
for (var ci = 0; ci < closers.length; ci++) {
  closers[ci].click();
}

// Step 2: 仍可见的弹窗（如无.icon-close）→ fallback .remove()
var dialogs = document.querySelectorAll('[class*="dialog"]');
for (var i = 0; i < dialogs.length; i++) {
  dialogs[i].remove();
}
```

---

## 5. 不能投递的原因分析

### 5.1 当前版本已禁用投递（最主要原因）

**代码证据**（service-worker.js:1398）：

```javascript
case 'START_SEND':
  state.phase = 'ready';
  state.sendQueue = [];
  state.sendQueueV6 = [];
  state.sendPhase = '';
  state.sendIndex = 0;
  state.sendProgress = null;
  persistState();
  sendResponse({ 
    success: false, 
    error: '当前插件包已禁用投递，只允许采集岗位。', 
    errorCode: 'SEND_DISABLED' 
  });
  return true;
```

**补发功能同样被禁用**（service-worker.js:1436）：

```javascript
sendResponse({ 
  success: false, 
  error: '当前插件包已禁用补发，只允许采集岗位。', 
  errorCode: 'SEND_DISABLED' 
});
```

### 5.2 DOM选择器失效

BOSS直聘频繁更新页面结构，以下选择器可能已失效：

```javascript
const SELECTORS = {
  jobs: {
    jobCard: 'li.job-card-box, .job-card-box, [class*="job-card-box"]',
    immediateChatBtn: 'a.op-btn-chat',  // 可能已变更
  },
  chatDetail: {
    chatInput: 'div#chat-input.chat-input',
    btnSend: 'button.btn-send',
    imageUpload: '.btn-sendimg input[type=file]',
  }
};
```

### 5.3 打招呼开关未开启（陷阱 #31）

**问题描述**：BOSS直聘的"自动打招呼"开关必须开启，否则点击"立即沟通"会整页跳转。

**代码应对**：

```javascript
// pre-flight检测
var greetPre = await ensureGreetingEnabled(searchTabs[0].id);
if (!greetPre.ok) {
  throw new Error('⚠️ 你的 BOSS「自动打招呼」功能未开启...');
}
```

**自动开启策略**：
1. API写开（主路径）
2. 设置页DOM点击（降级路径）

### 5.4 验证码拦截

代码中有完善的验证码检测机制：

```javascript
const CAPTCHA_SELECTORS = [
  '.captcha-box', '.verify-box', '.geetest_box',
  '#captcha', '.yoda-modal', '.nc_wrapper',
  '[class*="captcha"]', '[class*="verify"]', '.boss-popup-captcha',
];

function detectCaptcha() {
  for (const sel of CAPTCHA_SELECTORS) {
    const el = document.querySelector(sel);
    if (el && el.offsetParent !== null) {
      return { detected: true, selector: sel };
    }
  }
  return { detected: false };
}
```

### 5.5 空招呼语保险丝

**问题描述**：AI生成超时会产生空招呼语，发送空内容无意义。

**解决方案**：

```javascript
var GREETING_PLACEHOLDERS = ['生成失败，请刷新', '请重新上传清晰的简历图片'];

function isGreetingMissing(g) {
  var t = (g || '').trim();
  return !t || GREETING_PLACEHOLDERS.indexOf(t) >= 0;
}

function dropMissingGreetingJobs() {
  var dropped = state.sendQueueV6.filter(item => isGreetingMissing(item.greeting));
  state.sendQueueV6 = state.sendQueueV6.filter(item => !isGreetingMissing(item.greeting));
  // 记失败
}
```

---

## 6. 代码质量评估

### 6.1 优点

| 维度 | 评价 | 说明 |
|------|------|------|
| **架构设计** | ⭐⭐⭐⭐ | 分层清晰，职责分明 |
| **错误处理** | ⭐⭐⭐⭐⭐ | 完善的错误捕获和日志记录 |
| **反爬应对** | ⭐⭐⭐⭐ | 多维度应对BOSS反爬机制 |
| **状态管理** | ⭐⭐⭐⭐ | 持久化+恢复机制完善 |
| **代码注释** | ⭐⭐⭐⭐⭐ | 详细的注释和变更记录 |
| **诊断机制** | ⭐⭐⭐⭐⭐ | 丰富的诊断埋点和日志 |

### 6.2 待改进

| 问题 | 影响 | 建议 |
|------|------|------|
| 硬编码禁用投递 | 功能完全不可用 | 添加配置开关 |
| 选择器硬编码 | 页面更新后失效 | 动态选择器检测 |
| 无单元测试 | 难以回归验证 | 添加测试套件 |
| 无CI/CD | 手动部署易出错 | 配置自动化流水线 |

---

## 7. 改进建议

### 7.1 恢复投递功能

**方案**：添加功能开关配置项

```javascript
// 在options页面添加开关
chrome.storage.local.set({ sendEnabled: true });

// 在service-worker.js中读取配置
const { sendEnabled } = await chrome.storage.local.get('sendEnabled');
if (!sendEnabled) {
  sendResponse({ success: false, error: '投递功能已关闭' });
  return;
}
```

### 7.2 动态选择器检测

**方案**：在运行时检测选择器有效性

```javascript
function validateSelectors() {
  const results = {};
  for (const [key, value] of Object.entries(SELECTORS)) {
    const el = document.querySelector(value);
    results[key] = !!el;
  }
  return results;
}
```

### 7.3 添加测试套件

**建议**：使用 Jest 或 Mocha 进行单元测试

```javascript
// 测试选择器匹配
test('SELECTORS.jobs.jobCard should match', () => {
  document.body.innerHTML = '<li class="job-card-box"></li>';
  expect(document.querySelector(SELECTORS.jobs.jobCard)).not.toBeNull();
});
```

### 7.4 配置CI/CD

**建议**：使用 GitHub Actions 自动化构建和测试

```yaml
name: CI
on: [push, pull_request]
jobs:
  build:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - name: Install dependencies
        run: npm install
      - name: Run tests
        run: npm test
```

---

## 附录

### A. 核心文件说明

| 文件 | 行数 | 核心功能 |
|------|------|---------|
| service-worker.js | ~3000 | 消息中枢、状态管理、AI调用、发送协调 |
| content.js | ~950 | DOM操作、页面交互、消息监听 |
| job-sender.js | ~695 | 发送招呼语、发送简历、投递状态确认 |
| job-collector.js | ~170 | 岗位采集、无限滚动、标签聚类 |
| selectors.js | ~180 | DOM选择器定义、工具函数 |
| chat-monitor.js | ~88 | HR消息监听、自动回复 |

### B. 消息类型汇总

```
// Popup → SW
GET_STATE, SAVE_MUTABLE_STATE, START_COLLECT, STOP_COLLECT,
START_SEND, STOP_SEND, REGENERATE_GREETING, UPDATE_GREETING,
REWRITE_GREETING, GET_API_KEY, SAVE_API_KEY

// SW → Popup
STATE_UPDATE, ERROR

// Content → SW
JOBS_COLLECTED, COLLECT_PROGRESS, SEND_PROGRESS, SEND_ITEM_RESULT,
SEND_COMPLETE, CHAT_DETECTED, AUTO_REPLY_SENT, JD_FETCHED, PONG

// SW → Content
DO_COLLECT, DO_SEND, DO_STOP, PING

// v6 发送架构
WORKER_ACTIVATE, QUEUE_EMPTY, DO_BATCH_EXTRACT, EXTRACT_PROGRESS,
EXTRACT_COMPLETE, WORKER_SEND, WORKER_RESULT, WORKER_REPAIR,
CONFIRM_CHANGE_JOB_DIALOG, CAPTCHA_DETECTED
```

---

*本文档由 AI 自动生成，基于项目源码分析*
