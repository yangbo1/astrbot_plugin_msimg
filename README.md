# astrbot_plugin_msimg

> AstrBot 插件 — ModelScope 多模态生成（文生图 + 图生图），支持多模型切换，群聊私聊都支持

[![License](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
[![AstrBot](https://img.shields.io/badge/AstrBot-v4.26.5+-green.svg)](https://github.com/Soulter/AstrBot)
[![ModelScope](https://img.shields.io/badge/ModelScope-API-orange.svg)](https://api-inference.modelscope.cn/)

## ✨ 功能

- 🎨 **文生图** (`/msimg`)：用 ModelScope API 生成图片，支持多模型切换
- 🖼️ **图生图** (`/msimge`)：图像编辑 / 风格转换
- 📱 **手机端友好**：发完图后单独发命令即可，自动用最近一张图
- 💬 **群聊 + 私聊**：两种场景都支持找最近图片
- 🔄 **多模型管理** (`/msimgs` `/msimges`)：列出/切换文生图/图生图模型

## 📦 安装

### 方式 1：一键脚本（推荐）

```bash
curl -fsSL https://raw.githubusercontent.com/yangbo1/astrbot_plugin_msimg/main/install.sh -o install.sh
bash install.sh astrbot  # 把 astrbot 换成你的容器名
```

### 方式 2：手动部署

1. 下载 [最新 release](https://github.com/yangbo1/astrbot_plugin_msimg/releases)
2. 解压到本地
3. 复制到 AstrBot 容器：

```bash
CONTAINER=astrbot
docker cp astrbot_plugin_msimg $CONTAINER:/tmp/
docker exec $CONTAINER bash -c "
  rm -rf /AstrBot/data/plugins/astrbot_plugin_msimg
  mkdir -p /AstrBot/data/plugins/astrbot_plugin_msimg
  cp -r /tmp/astrbot_plugin_msimg/* /AstrBot/data/plugins/astrbot_plugin_msimg/
"
docker restart $CONTAINER
```

## ⚙️ 配置

打开 AstrBot WebUI → 插件管理 → 找到 `msimg` → 配置：

```json
{
  "api_key": "ms-你的魔搭token",
  "models": [
    "Qwen/Qwen-Image",
    "Tongyi-MAI/Z-Image",
    "black-forest-labs/FLUX.1-schnell",
    "stabilityai/stable-diffusion-3.5-large"
  ],
  "current_model": "Qwen/Qwen-Image",
  "img2img_models": [
    "Qwen/Qwen-Image-Edit-2511"
  ],
  "current_img2img_model": "Qwen/Qwen-Image-Edit-2511",
  "default_size": "1024x1024"
}
```

### 获取 ModelScope API Token

1. 访问 https://modelscope.cn/my/myaccesstoken
2. 登录后点击「创建新的访问令牌」
3. 复制 token 填到 `api_key`

## 📖 命令

| 命令 | 说明 |
|---|---|
| `/msimg <描述>` | 文生图 |
| `/msimgs` | 列出文生图模型 |
| `/msimgs <模型id>` | 切换文生图模型 |
| `/msimge <指令>` | 图生图 / 图像编辑（附图，或自动用最近一张，群聊+私聊都支持）|
| `/msimges` | 列出图生图模型 |
| `/msimges <模型id>` | 切换图生图模型 |

### 常用模型

**文生图**：
- `Qwen/Qwen-Image` - 通义千问文生图
- `Tongyi-MAI/Z-Image` - 快速文生图
- `black-forest-labs/FLUX.1-schnell` - FLUX 快速版
- `stabilityai/stable-diffusion-3.5-large` - SD 3.5

**图生图**：
- `Qwen/Qwen-Image-Edit-2511` - 通义图像编辑 2511

## 💡 使用示例

**PC 端**（同消息发图+命令）：
```
[图] /msimge 把背景改成雪山
```

**手机端**（分开发，更方便）：
```
[发一张图]
/msimge 把图润色一下
```

**私聊**（同样支持）：
```
[私聊发图]
/msimge 把这个图改成卡通风格
```

**切换模型**：
```
/msimgs
📋 文生图模型:
  1. Qwen/Qwen-Image ✅ 当前
  2. Tongyi-MAI/Z-Image
  3. black-forest-labs/FLUX.1-schnell
  4. stabilityai/stable-diffusion-3.5-large

切换: /msimgs <模型id>

/msimgs Tongyi-MAI/Z-Image
✅ 文生图已切换到: Tongyi-MAI/Z-Image
```

## 🐛 故障排查

### 错误：`未配置 ModelScope API key`
在 WebUI 插件配置里填 `api_key`。

### 错误：`API 400: invalid image format`
- 当前消息没图？先发图再发命令
- 如果图太大（>3.7MB），换张小图

### 错误：`任务超时`
- 默认超时 10 分钟，请重试
- 检查 ModelScope 服务是否正常

### 错误：`当前消息和最近聊天记录里都没找到图片`
- 群里/私聊没发过图
- 私聊需要 bot 是用户好友

### 错误：`未授权`
- 检查 `api_key` 是否正确
- 重新申请 token

## 🔧 进阶配置

### 自定义尺寸

在 WebUI 配置 `default_size` 字段：

- `1024x1024` - 正方形
- `1024x1792` - 竖版
- `1792x1024` - 横版
- `512x512` - 快速小图

### 固定随机种子

```json
{
  "seed": 12345
}
```

`-1` 表示随机。

### 反向 prompt

```json
{
  "negative_prompt": "低分辨率, 模糊, 变形, 多余手指"
}
```

## 📝 更新日志

### v1.8.4 (2026-07-14)
- 🐛 修复：私聊场景下用 `get_friend_msg_history`（之前是 `get_group_msg_history`，私聊直接 return）
- 💬 现在群聊和私聊都支持「手机端用最近一张图」

### v1.8.3 (2026-07-14)
- 🐛 修复：聊天历史 image segment 的 `data.file` 是纯文件名（napcat 容器内），改为优先用 `data.url`（公网 URL）

### v1.8.2
- 🐛 修复：`call_api` → `call_action`（aiocqhttp API 名称错误）

### v1.8.1
- 🆕 图生图手机端友好：自动用最近一张图（缓存 + OneBot v11 `get_group_msg_history` 兜底）

### v1.7.0
- 🐛 修复：图生图时 napcat 缓存本地路径 base64 编码

### v1.5.0
- 🆕 ModelScope 异步 API 接入
- 🆕 修复：必须加 `X-ModelScope-Async-Mode: true` header

### v1.0.0
- 🎉 初版：文生图 + 图生图

## 🤝 贡献

欢迎 PR 和 issue！

## 📄 License

[MIT](LICENSE) License
