# SelfLock Agent

SelfLock 是面向个人的 iPhone 专注助手。打开 App，授权屏幕使用时间，在系统选择器里只选择抖音，然后点击「屏蔽抖音」。也可以在对话框提出屏蔽请求，App 会在本地弹出确认框。屏蔽可通过 App 的「解除屏蔽」按钮解除。

## 编译

GitHub Actions 使用标准 Apple Silicon `macos-15` Runner，推送代码或手动触发后生成 Xcode 项目并执行无签名设备编译。Mac 上也可在仓库根目录运行工作流中的命令。

真机需要有 Family Controls 权限的签名和描述文件。将 `project.yml` 的 Bundle ID 改成自己的 ID，生成项目，在 Xcode 中选择自己的开发团队并核对 Family Controls 功能可用后部署到 iOS 16 或更新的 iPhone。无签名编译用于检查源码。

## AI 对话

在服务端环境变量中设置 `OPENAI_API_KEY` 和独立的高熵 `SELFLOCK_TOKEN`（至少 32 个字符）。运行 `python bridge/server.py`。服务监听 `127.0.0.1:8080`，请在可信环境中配置 HTTPS 反向代理，再把 HTTPS 地址和桥接令牌填入 iPhone App 的「连接设置」。可用 `GET /health` 检查服务是否启动。`OPENAI_MODEL` 可选，默认 `gpt-4.1-mini`。

对话发送最近消息给桥接服务，由服务端调用 OpenAI。屏幕使用时间授权和系统选择器中的 App 令牌保存在 iPhone 上。

## 真机验收

1. 授权并仅选择抖音，点击屏蔽按钮，检查启动抖音时是否出现系统屏蔽页。
2. 重启 iPhone，先尝试启动抖音，再打开 SelfLock 并再次验证屏蔽。
3. 解除屏蔽并确认抖音恢复可用。
4. 配好桥接后发送普通对话，再发送「帮我屏蔽抖音」，验证确认前后行为。
