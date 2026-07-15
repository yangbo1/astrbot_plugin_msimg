# 推送指南：把插件推到 GitHub

## 一次性步骤

### 1. GitHub 创建仓库

打开 https://github.com/new ：

- **Repository name**: `astrbot_plugin_msimg`
- **Description**: `AstrBot 插件 - ModelScope 多模态生成 (文生图/图生图)`
- **Public** ✅
- ⚠️ **不要**勾选 "Add a README file" / "Add .gitignore" / "Choose a license"（**用**包内自带的）

点 **Create repository**

### 2. 本地初始化并推送

把 `astrbot_plugin_msimg` 目录复制到本地（或者在服务器上直接操作）：

```bash
cd astrbot_plugin_msimg

# 初始化 git
git init
git add .
git commit -m "feat: v1.8.4 ModelScope 多模态生成 (文生图+图生图, 群聊私聊双支持)"

# 设置 main 分支
git branch -M main

# 关联你的仓库
git remote add origin https://github.com/yangbo1/astrbot_plugin_msimg.git

# 推送
git push -u origin main
```

### 3. 创建 Release

GitHub 仓库页面 → 右侧 **Releases** → **Create a new release**：

- **Choose a tag**: `v1.8.4` (点 "Create new tag")
- **Release title**: `v1.8.4 - 私聊支持`
- **Describe this release**:
  ```markdown
  ## v1.8.4 - 私聊支持
  
  ### 修复
  - 🐛 私聊场景下用 `get_friend_msg_history` 查历史图片
  - 💬 现在群聊和私聊都支持「手机端用最近一张图」
  
  ### 完整更新日志
  - v1.8.4 私聊支持
  - v1.8.3 修复聊天历史图 URL 解析
  - v1.8.2 修复 `call_action` API 名称
  - v1.8.1 图生图手机端友好（缓存+API 兜底）
  - v1.7.0 napcat 缓存本地路径 base64 编码
  - v1.5.0 ModelScope 异步 API
  - v1.0.0 初版
  ```
- **Attach binaries**: 把 `astrbot_plugin_msimg.zip` 拖进去上传
- 点 **Publish release**

### 4. 完成 ✅

- 仓库地址：https://github.com/yangbo1/astrbot_plugin_msimg
- Release 下载：https://github.com/yangbo1/astrbot_plugin_msimg/releases

## 后续更新插件

```bash
# 改了代码
git add .
git commit -m "fix: xxx"
git push

# 改了代码 + 要发新 release
git tag v1.8.5
git push origin v1.8.5
# 然后 GitHub 上去 Create release from tag
```

## README 占位符检查

`README.md` 里**没**有 `你的用户名` 占位符了，**全部**已经替换为 `yangbo1`，**直接 push 即可**。

---

## 如果想被收录到 AstrBot 官方插件市场

去 https://github.com/Soulter/AstrBot/issues 提个 issue，说明你的插件名和功能，官方收录后会出现在 https://github.com/Soulter/AstrBot 仓库的插件列表里。
