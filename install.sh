#!/bin/bash
# 一键部署 msimg 插件 (ModelScope 文生图+图生图) 到 AstrBot 容器
# v1.8.1 - 图生图手机端友好 (API 查聊天历史, 不依赖 EventMessageType)
# 用法: bash deploy_msimg.sh [容器名]   # 默认 astrbot
set -e

CONTAINER="${1:-astrbot}"
PLUGIN_DIR="/AstrBot/data/plugins/astrbot_plugin_msimg"

echo "=== 部署 msimg 插件 (v1.8.1 图生图手机端友好) 到容器: $CONTAINER ==="

if ! docker ps --format '{{.Names}}' | grep -q "^${CONTAINER}$"; then
  echo "❌ 容器 $CONTAINER 不存在, 当前运行中的容器:"
  docker ps --format '   {{.Names}}'
  echo ""
  echo "用法: bash $0 <你的AstrBot容器名>"
  exit 1
fi

echo "[1/5] 创建插件目录 $PLUGIN_DIR ..."
docker exec $CONTAINER bash -c "rm -rf $PLUGIN_DIR && mkdir -p $PLUGIN_DIR"

echo "[2/5] 写入 main.py ..."
docker exec -i $CONTAINER bash -c "cat > $PLUGIN_DIR/main.py" <<'PYEOF'
"""
AstrBot 插件: ModelScope 文生图 + 图生图 (多模型切换)

命令:
  /msimg <描述>     文生图
  /msimgs           列出文生图模型
  /msimgs <id>      切换文生图模型

  /msimge <指令>    图生图 / 图像编辑 (需附图, 或自动用最近一张)
  /msimges          列出图生图模型
  /msimges <id>     切换图生图模型

关键: ModelScope 异步 API header
  - 提交: X-ModelScope-Async-Mode: true
  - 轮询: X-ModelScope-Task-Type: image_generation
  - 图生图: 传 base64 data URL (避货 ModelScope 下载不到外网临时签名图)
  - 手机端: 当前消息没图就调 OneBot API 查聊天历史找最近一张
"""
import asyncio
import base64
import time
import aiohttp
from astrbot.api.event import filter
from astrbot.api.star import Context, Star, register
from astrbot.api.message_components import Image
from astrbot.api import logger


@register("msimg", "Mavis", "ModelScope 文生图+图生图 (多模型)", "1.8.1")
class MSImagePlugin(Star):
    API_URL = "https://api-inference.modelscope.cn/v1/images/generations"
    TASK_URL = "https://api-inference.modelscope.cn/v1/tasks/{task_id}"

    def __init__(self, context: Context, config: dict):
        super().__init__(context)
        self.config = config
        self.config.setdefault("models", [
            "Qwen/Qwen-Image",
            "Tongyi-MAI/Z-Image",
            "black-forest-labs/FLUX.1-schnell",
            "stabilityai/stable-diffusion-3.5-large",
        ])
        self.config.setdefault("current_model", "Qwen/Qwen-Image")
        self.config.setdefault("img2img_models", [
            "Qwen/Qwen-Image-Edit-2511",
        ])
        self.config.setdefault("current_img2img_model", "Qwen/Qwen-Image-Edit-2511")
        self.config.setdefault("api_key", "")
        self.config.setdefault("default_size", "1024x1024")
        self.config.setdefault("negative_prompt", "")
        self.config.setdefault("steps", 30)
        self.config.setdefault("guidance", 7.5)
        self.config.setdefault("seed", -1)
        # ★ 缓存: key=scope, value={"ts": float, "url": str}
        self._recent_images: dict = {}
        logger.info(
            f"[msimg] init: t2i={len(self.config.get('models', []))} "
            f"i2i={len(self.config.get('img2img_models', []))} "
            f"has_key={bool(self.config.get('api_key', '').strip())}"
        )

    def _stop(self, event):
        try:
            event.stop_propagation()
        except Exception:
            pass

    def _extract_image_url(self, event) -> str:
        try:
            for comp in event.get_messages():
                if isinstance(comp, Image):
                    src = comp.file or comp.url or ""
                    if src:
                        logger.info(f"[msimg] extracted image src: {src[:120]}")
                        return src
        except Exception:
            pass
        return ""

    def _get_scope(self, event) -> str:
        try:
            from astrbot.core.platform.sources.aiocqhttp.aiocqhttp_message_event import AiocqhttpMessageEvent
            if isinstance(event, AiocqhttpMessageEvent):
                gid = event.get_group_id()
                if gid:
                    return f"group:{gid}"
                uid = event.get_sender_id()
                if uid:
                    return f"private:{uid}"
        except Exception:
            pass
        return "default"

    def _save_recent_image(self, event, image_url: str):
        scope = self._get_scope(event)
        bucket = self._recent_images.setdefault(scope, [])
        bucket.append({"ts": time.time(), "url": image_url})
        if len(bucket) > 30:
            del bucket[:-30]
        logger.info(f"[msimg] cached image for {scope}, bucket size={len(bucket)}")

    def _get_recent_cached(self, event, max_age_sec: int = 3600) -> tuple:
        scope = self._get_scope(event)
        bucket = self._recent_images.get(scope, [])
        now = time.time()
        for item in reversed(bucket):
            if now - item["ts"] <= max_age_sec:
                return item["url"], item["ts"]
        return "", 0

    async def _get_recent_image_via_api(self, event, lookback: int = 15) -> str:
        """通过 OneBot v11 查最近 N 条消息找图 (群聊 get_group_msg_history, 私聊 get_friend_msg_history)"""
        try:
            from astrbot.core.platform.sources.aiocqhttp.aiocqhttp_message_event import AiocqhttpMessageEvent
            if not isinstance(event, AiocqhttpMessageEvent):
                return ""
            bot = event.bot
            group_id = event.get_group_id()
            user_id = event.get_sender_id()
            if group_id:
                result = await bot.call_action(
                    "get_group_msg_history",
                    group_id=int(group_id),
                    message_seq=0,
                    count=lookback,
                )
            elif user_id:
                result = await bot.call_action(
                    "get_friend_msg_history",
                    user_id=int(user_id),
                    message_seq=0,
                    count=lookback,
                )
            else:
                return ""
            msgs = []
            if isinstance(result, dict):
                msgs = result.get("messages") or []
            elif isinstance(result, list):
                msgs = result
            for msg in reversed(msgs):
                segs = msg.get("message") if isinstance(msg, dict) else None
                if not segs:
                    continue
                for seg in segs:
                    if not isinstance(seg, dict):
                        continue
                    if seg.get("type") == "image":
                        data = seg.get("data") or {}
                        # ★ 优先 url (公网 URL, AstrBot 能下载)
                        url = data.get("url") or ""
                        if not url:
                            file_field = data.get("file") or ""
                            if file_field.startswith("/"):
                                url = file_field
                        if url:
                            logger.info(f"[msimg] recent image via API: {url[:120]}")
                            return url
        except Exception as e:
            logger.warning(f"[msimg] get_group_msg_history failed: {e}")
        return ""

    async def _download(self, session: aiohttp.ClientSession, url: str) -> bytes:
        async with session.get(url) as r:
            if r.status != 200:
                raise RuntimeError(f"下载图片失败: HTTP {r.status}, url={url[:120]}")
            return await r.read()

    def _local_image_to_data_url(self, path: str) -> str:
        from pathlib import Path
        if path.startswith("file://"):
            path = path[7:]
        p = Path(path)
        if not p.exists():
            raise RuntimeError(f"本地图片不存在: {path}")
        if not p.is_file():
            raise RuntimeError(f"不是文件: {path}")
        data = p.read_bytes()
        if not data or len(data) < 100:
            raise RuntimeError(f"本地图片数据异常 (size={len(data)})")
        mime = "image/jpeg"
        if data[:8] == b"\x89PNG\r\n\x1a\n":
            mime = "image/png"
        elif data[:2] == b"\xff\xd8":
            mime = "image/jpeg"
        elif data[:4] == b"GIF8":
            mime = "image/gif"
        elif data[:4] == b"RIFF" and data[8:12] == b"WEBP":
            mime = "image/webp"
        b64 = base64.b64encode(data).decode()
        MAX_B64 = 5_000_000
        if len(b64) > MAX_B64:
            raise RuntimeError(f"源图过大 ({len(data)//1024}KB), 请换张小于 3.7MB 的图")
        logger.info(f"[msimg] local image: {path} {len(data)//1024}KB mime={mime}")
        return f"data:{mime};base64,{b64}"

    async def _download_image_as_data_url(self, session: aiohttp.ClientSession, url: str) -> str:
        headers = {"User-Agent": "Mozilla/5.0"}
        try:
            async with session.get(url, headers=headers, timeout=aiohttp.ClientTimeout(total=60)) as r:
                if r.status != 200:
                    raise RuntimeError(f"下载源图 HTTP {r.status}")
                data = await r.read()
        except Exception as e:
            raise RuntimeError(f"下载源图失败: {e}")
        if not data or len(data) < 100:
            raise RuntimeError(f"源图数据异常 (size={len(data)})")
        mime = "image/jpeg"
        if data[:8] == b"\x89PNG\r\n\x1a\n":
            mime = "image/png"
        elif data[:2] == b"\xff\xd8":
            mime = "image/jpeg"
        elif data[:4] == b"GIF8":
            mime = "image/gif"
        elif data[:4] == b"RIFF" and data[8:12] == b"WEBP":
            mime = "image/webp"
        b64 = base64.b64encode(data).decode()
        MAX_B64 = 5_000_000
        if len(b64) > MAX_B64:
            raise RuntimeError(f"源图过大 ({len(data)//1024}KB), 请换张小于 3.7MB 的图")
        logger.info(f"[msimg] src image: {len(data)//1024}KB mime={mime} -> base64 {len(b64)//1024}KB")
        return f"data:{mime};base64,{b64}"

    async def _to_data_url(self, src: str) -> str:
        if src.startswith("file://"):
            return self._local_image_to_data_url(src)
        if src.startswith("/"):
            return self._local_image_to_data_url(src)
        if src.startswith("data:"):
            return src
        if src.startswith(("http://", "https://")):
            async with aiohttp.ClientSession() as session:
                return await self._download_image_as_data_url(session, src)
        raise RuntimeError(f"无法处理的图片源: {src[:80]}")

    async def _ms_call(self, prompt: str, model: str, image_url: str = "") -> bytes:
        import json as _json
        api_key = self.config.get("api_key", "").strip()
        if not api_key:
            raise ValueError("未配置 ModelScope API key (请在 WebUI 插件配置里填 api_key)")
        payload = {"model": model, "prompt": prompt, "n": 1, "size": self.config.get("default_size", "1024x1024")}
        if image_url:
            payload["image_url"] = image_url
        neg = self.config.get("negative_prompt", "").strip()
        if neg:
            payload["negative_prompt"] = neg
        steps = self.config.get("steps")
        if steps and steps > 0:
            payload["num_inference_steps"] = int(steps)
        g = self.config.get("guidance")
        if g and g > 0:
            payload["guidance_scale"] = float(g)
        seed = self.config.get("seed", -1)
        if isinstance(seed, int) and seed >= 0:
            payload["seed"] = seed
        submit_headers = {
            "Authorization": f"Bearer {api_key}",
            "Content-Type": "application/json",
            "X-ModelScope-Async-Mode": "true",
        }
        poll_headers = {
            "Authorization": f"Bearer {api_key}",
            "X-ModelScope-Task-Type": "image_generation",
        }
        timeout = aiohttp.ClientTimeout(total=300)
        async with aiohttp.ClientSession(timeout=timeout) as session:
            async with session.post(self.API_URL, headers=submit_headers, json=payload) as resp:
                text = await resp.text()
                if resp.status != 200:
                    raise RuntimeError(f"API {resp.status}: {text[:500]}")
                try:
                    data = _json.loads(text)
                except Exception as e:
                    raise RuntimeError(f"API 响应解析失败: {e}, body={text[:300]}")
            logger.info(f"[msimg] submit resp: {_json.dumps(data)[:300]}")
            imgs = data.get("images") if isinstance(data, dict) else None
            if imgs:
                first = imgs[0]
                url = first.get("url") if isinstance(first, dict) else (first if isinstance(first, str) else "")
                if url:
                    return await self._download(session, url)
            task_id = data.get("task_id")
            if not task_id:
                raise RuntimeError(f"API 响应无 images/task_id: {str(data)[:500]}")
            poll_url = self.TASK_URL.format(task_id=task_id)
            logger.info(f"[msimg] async task: {task_id}, start polling")
            for i in range(120):
                await asyncio.sleep(5)
                async with session.get(poll_url, headers=poll_headers) as r:
                    if r.status != 200:
                        logger.warning(f"[msimg] poll HTTP {r.status}, retry")
                        continue
                    try:
                        result = await r.json(content_type=None)
                    except Exception as e:
                        logger.warning(f"[msimg] poll json err: {e}, retry")
                        continue
                status = (result.get("task_status") or "").upper()
                if i % 6 == 0:
                    logger.info(f"[msimg] task {task_id[:8]}... status={status} (poll #{i})")
                if status in ("SUCCEED", "SUCCESS", "SUCCEEDED"):
                    output_images = result.get("output_images") or []
                    if not output_images:
                        output = result.get("output") or {}
                        output_images = output.get("images") or output.get("results") or []
                    if not output_images:
                        raise RuntimeError(f"任务成功但无 output_images: {str(result)[:500]}")
                    img_url = output_images[0]
                    if not isinstance(img_url, str):
                        img_url = img_url.get("url") if isinstance(img_url, dict) else ""
                    if not img_url:
                        raise RuntimeError(f"output_images[0] 无 url: {output_images[0]!r}")
                    logger.info(f"[msimg] task done, downloading {img_url[:100]}")
                    return await self._download(session, img_url)
                if status in ("FAILED", "CANCELED", "CANCELLED"):
                    raise RuntimeError(f"任务失败: status={status}, body={str(result)[:300]}")
            raise RuntimeError(f"任务超时 (10 分钟): {task_id}")

    @filter.command("msimg")
    async def msimg(self, event, prompt: str = ""):
        if not prompt or not prompt.strip():
            yield event.plain_result(
                "🎨 ModelScope 文生图 / 图生图\n"
                "用法:\n"
                "  /msimg <描述>          文生图\n"
                "  /msimgs                列出文生图模型\n"
                "  /msimgs <模型id>       切换文生图模型\n"
                "  /msimge <指令>         图生图 (附图 或 自动用最近一张)\n"
                "  /msimges               列出图生图模型\n"
                "  /msimges <模型id>      切换图生图模型\n"
                "例: /msimg 一只可爱的猫"
            )
            self._stop(event)
            return
        api_key = self.config.get("api_key", "").strip()
        if not api_key:
            yield event.plain_result(
                "❌ 未配置 ModelScope API key\n"
                "请到 WebUI → 插件管理 → msimg → 配置里填 api_key\n"
                "token 申请: https://modelscope.cn/my/myaccesstoken"
            )
            self._stop(event)
            return
        model = self.config.get("current_model", "")
        if not model:
            yield event.plain_result("❌ 当前文生图模型未配置, 用 /msimgs 查看/切换")
            self._stop(event)
            return
        yield event.plain_result(f"🎨 正在生成 ({model}): {prompt[:50]}...\n(可能需要 10-60 秒)")
        try:
            data = await self._ms_call(prompt, model)
            logger.info(f"[msimg] ok: {len(data)} bytes, model={model}, prompt={prompt[:30]!r}")
            yield event.chain_result([Image.fromBytes(data)])
            yield event.plain_result(f"✅ 已生成 ({len(data)//1024}KB, model={model})")
        except Exception as e:
            logger.error(f"[msimg] failed: {e}")
            yield event.plain_result(f"❌ 生成失败: {e}")
        self._stop(event)

    @filter.command("msimgs")
    async def msimgs(self, event, model_id: str = ""):
        models = self.config.get("models", []) or []
        current = self.config.get("current_model", "")
        if not model_id:
            if not models:
                yield event.plain_result("❌ 没配置文生图模型, 请到 WebUI 插件配置里填 models")
            else:
                lines = ["📋 文生图模型:"]
                for i, mid in enumerate(models, 1):
                    marker = " ✅ 当前" if mid == current else ""
                    lines.append(f"  {i}. {mid}{marker}")
                lines.append("")
                lines.append("切换: /msimgs <模型id>")
                yield event.plain_result("\n".join(lines))
        else:
            if model_id not in models:
                yield event.plain_result(
                    f"❌ 文生图模型 {model_id} 不在配置中\n可用: {', '.join(models)}"
                )
            else:
                self.config["current_model"] = model_id
                logger.info(f"[msimg] current_model (t2i) -> {model_id}")
                yield event.plain_result(f"✅ 文生图已切换到: {model_id}")
        self._stop(event)

    @filter.command("msimge")
    async def msimge(self, event, prompt: str = ""):
        if not prompt or not prompt.strip():
            yield event.plain_result(
                "🎨 图生图 / 图像编辑\n"
                "用法: 附图 + /msimge <修改指令>\n"
                "或: 发完图后, 直接 /msimge <指令> (自动用最近一张)\n"
                "例: /msimge 把背景改成雪山\n"
                "例: /msimge 转成动漫风格"
            )
            self._stop(event)
            return
        api_key = self.config.get("api_key", "").strip()
        if not api_key:
            yield event.plain_result(
                "❌ 未配置 ModelScope API key\n"
                "请到 WebUI → 插件管理 → msimg → 配置里填 api_key"
            )
            self._stop(event)
            return
        # ★ 优先当前消息的图 -> 缓存 -> API 查聊天历史 (手机端友好)
        image_url = self._extract_image_url(event)
        used_recent = False
        recent_src = ""
        if not image_url:
            # 1. 缓存
            cached_url, recent_ts = self._get_recent_cached(event)
            if cached_url:
                image_url = cached_url
                used_recent = True
                recent_src = "缓存"
            else:
                # 2. 兜底: 调 OneBot v11 API 查最近 15 条消息
                api_url = await self._get_recent_image_via_api(event)
                if api_url:
                    image_url = api_url
                    used_recent = True
                    recent_src = "聊天历史"
                    self._save_recent_image(event, api_url)
        if not image_url:
            yield event.plain_result(
                "❌ 当前消息和最近聊天记录里都没找到图片\n"
                "💡 手机端: 先发图, 再回 /msimge <指令> 即可\n"
                "💡 PC 端: 图+指令 同一消息发出"
            )
            self._stop(event)
            return
        # 顺便把当前消息的图存缓存
        if not used_recent:
            self._save_recent_image(event, image_url)
        model = self.config.get("current_img2img_model", "")
        if not model:
            models = self.config.get("img2img_models", [])
            model = models[0] if models else "Qwen/Qwen-Image-Edit-2511"
            self.config["current_img2img_model"] = model
        try:
            data_url = await self._to_data_url(image_url)
        except Exception as e:
            yield event.plain_result(f"❌ 处理源图失败: {e}")
            self._stop(event)
            return
        if used_recent:
            yield event.plain_result(f"💡 自动用最近一张图 ({recent_src})\n🎨 正在编辑 ({model}): {prompt[:50]}...\n(可能需要 10-60 秒)")
        else:
            yield event.plain_result(f"🎨 正在编辑 ({model}): {prompt[:50]}...\n(可能需要 10-60 秒)")
        try:
            data = await self._ms_call(prompt, model, image_url=data_url)
            logger.info(
                f"[msimg] i2i ok: {len(data)} bytes, model={model}, "
                f"prompt={prompt[:30]!r}, src={image_url[:80]}, used_recent={used_recent}"
            )
            yield event.chain_result([Image.fromBytes(data)])
            yield event.plain_result(f"✅ 已编辑 ({len(data)//1024}KB, model={model})")
        except Exception as e:
            logger.error(f"[msimg] i2i failed: {e}")
            yield event.plain_result(f"❌ 编辑失败: {e}")
        self._stop(event)

    @filter.command("msimges")
    async def msimges(self, event, model_id: str = ""):
        models = self.config.get("img2img_models", []) or []
        current = self.config.get("current_img2img_model", "")
        if not model_id:
            if not models:
                yield event.plain_result("❌ 没配置图生图模型, 请到 WebUI 插件配置里填 img2img_models")
            else:
                lines = ["🖼️ 图生图模型:"]
                for i, mid in enumerate(models, 1):
                    marker = " ✅ 当前" if mid == current else ""
                    lines.append(f"  {i}. {mid}{marker}")
                lines.append("")
                lines.append("切换: /msimges <模型id>")
                yield event.plain_result("\n".join(lines))
        else:
            if model_id not in models:
                yield event.plain_result(
                    f"❌ 图生图模型 {model_id} 不在配置中\n可用: {', '.join(models)}"
                )
            else:
                self.config["current_img2img_model"] = model_id
                logger.info(f"[msimg] current_img2img_model -> {model_id}")
                yield event.plain_result(f"✅ 图生图已切换到: {model_id}")
        self._stop(event)
PYEOF

echo "[3/5] 写入 _conf_schema.json ..."
docker exec -i $CONTAINER bash -c "cat > $PLUGIN_DIR/_conf_schema.json" <<'JSONEOF'
{
  "api_key": {
    "type": "string",
    "description": "ModelScope API token (在魔搭 https://modelscope.cn/my/myaccesstoken 申请)",
    "default": ""
  },
  "models": {
    "type": "list",
    "description": "文生图模型 id 列表, 用 /msimgs <id> 切换",
    "default": [
      "Qwen/Qwen-Image",
      "Tongyi-MAI/Z-Image",
      "black-forest-labs/FLUX.1-schnell",
      "stabilityai/stable-diffusion-3.5-large"
    ]
  },
  "current_model": {
    "type": "string",
    "description": "当前文生图模型 id (用 /msimgs <id> 切换)",
    "default": "Qwen/Qwen-Image"
  },
  "img2img_models": {
    "type": "list",
    "description": "图生图模型 id 列表, 用 /msimges <id> 切换",
    "default": [
      "Qwen/Qwen-Image-Edit-2511"
    ]
  },
  "current_img2img_model": {
    "type": "string",
    "description": "当前图生图模型 id (用 /msimges <id> 切换)",
    "default": "Qwen/Qwen-Image-Edit-2511"
  },
  "default_size": {
    "type": "string",
    "description": "图片尺寸, 例 1024x1024, 512x768, 1024x1792",
    "default": "1024x1024"
  },
  "negative_prompt": {
    "type": "string",
    "description": "反向 prompt (留空则不发, 提高图片质量)",
    "default": ""
  },
  "steps": {
    "type": "int",
    "description": "采样步数 (越大越慢但质量越高, 20-50)",
    "default": 30
  },
  "guidance": {
    "type": "float",
    "description": "引导系数 CFG (一般 7-12)",
    "default": 7.5
  },
  "seed": {
    "type": "int",
    "description": "随机种子 (-1 = 随机)",
    "default": -1
  }
}
JSONEOF

echo "[4/5] 写入 metadata.yaml ..."
docker exec -i $CONTAINER bash -c "cat > $PLUGIN_DIR/metadata.yaml" <<'METAEOF'
name: msimg
desc: ModelScope 文生图+图生图插件 (异步 API), 图生图手机端友好 (自动用最近一张)
version: 1.8.1
author: Mavis
METAEOF

echo "[5/5] 重启 AstrBot 容器 $CONTAINER ..."
docker restart $CONTAINER
sleep 4

echo ""
echo "=== 验证加载 ==="
docker logs --tail 100 $CONTAINER 2>&1 | grep -i "msimg" | tail -10
echo ""
echo "✅ 部署完成 (v1.8.1 图生图手机端友好, 无 EventMessageType 依赖)!"
echo ""
echo "命令:"
echo "  /msimg <描述>          文生图"
echo "  /msimgs                列出/切换文生图模型"
echo "  /msimge <指令>         图生图 (附图 或 自动用最近一张)"
echo "  /msimges               列出/切换图生图模型"
echo ""
echo "手机端流程:"
echo "  1. 先发图"
echo "  2. 单独发: /msimge 把背景改成雪山"
echo "  3. 插件自动查最近 15 条聊天历史找图, 调 ModelScope 编辑"
echo ""
echo "实时日志: docker logs -f $CONTAINER | grep msimg"
