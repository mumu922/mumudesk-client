# MuMuDesk Web 远控组件

`index.html` 是登录控制台之外的独立远控页面，入口为 `/remote/`。页面只显示真实的连接、路由和首帧状态，不含模拟会话。部署层可以注入 `window.MUMUDESK_WEB_CONNECT(deviceId, { password })`，也可以注入 `window.MUMUDESK_WEB_PROTOBUF`，由页面使用内置 `gateway.js` 创建会话。后者至少需要 `encode(message)`、`decode(bytes)`，若使用设备密码还必须提供 `authenticate({ deviceId, password, send })`。密码只交给端到端认证回调，不会发送到网关 REST 或 URL。

```js
{
  route: 'direct' | 'relay' | 'unknown',
  send(message),
  onFrame(callback),
  close()
}
```

`send` 接收消息对象，不能把设备密码或长期令牌放进消息。页面在获得会话对象后才显示“已连接”，收到 `VideoDecoder` 的真实输出后才显示画面和 FPS。没有注入网关时，点击连接会显示“未配置网关”，不会伪造成功。直连失败时，`WebRemoteSession` 会按 Lux 契约申请独立 `relay_ticket`，以 WSS 二进制帧兜底，并等待网关 `ready` 回执后才标为中继连接。

组件专项测试（当前 36 项）：

```powershell
node --test web/remote/test/*.mjs
```

这些测试覆盖分片、WSS 地址校验、一次性票据字段约束、直连失败后的 relay_ticket/WSS 二进制兜底、输入释放、文本/RGBA 剪贴板字段和文件传输确认顺序。它们不能替代真实网关、两台设备、授权弹窗或异网验收。正式接入还需要 Lux 提供一次性票据接口、WSS 信令与中继回执、协议编解码和实际中转路由回执。
