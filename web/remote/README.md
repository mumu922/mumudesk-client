# MuMuDesk Web 远控组件

`index.html` 是登录控制台之外的独立远控页面，入口为 `/remote/`。页面只显示真实的连接、路由和首帧状态，不含模拟会话。当前页面直接使用仓库内的 `gateway.js`、`peer.js` 和 protobuf 实现，不需要注入 `window.MUMUDESK_WEB_CONNECT` 或 `window.MUMUDESK_WEB_PROTOBUF`。这两个旧的部署注入约定不会被页面读取，部署时只需提供同源 API、可信设备目录和 WSS Gateway。设备密码只保留在浏览器端的端到端认证流程中，不会发送到网关 REST 或 URL。

```js
{
  route: 'direct' | 'relay' | 'unknown',
  deferredStart: true,
  start(ui),
  send(message),
  onFrame(callback),
  addMessageListener(callback),
  onState(callback),
  onStats(callback),
  close()
}
```

`send` 接收消息对象，不能把设备密码或长期令牌放进消息。页面在获得会话对象后才显示“已连接”，收到 `VideoDecoder` 的真实输出后才显示画面和 FPS。没有注入网关时，点击连接会显示“未配置网关”，不会伪造成功。直连失败时，`WebRemoteSession` 会按网关契约申请独立 `relay_ticket`，以 WSS 二进制帧兜底，并等待网关 `ready` 回执后才标为中继连接。

`peer.js` 内置的 ID 服务信任根必须与后端 `MUMUDESK_ID_SERVER_PUBLIC_KEY` 以及 MuMuDesk 客户端编译时使用的公钥相同。后端目录签名校验通过而浏览器身份校验失败时，先核对这三处配置，不要把设备自报公钥放进目录。

组件专项测试：

```powershell
node --test web/remote/test/*.mjs
```

这些测试覆盖分片、WSS 地址校验、一次性票据字段约束、直连失败后的 relay_ticket/WSS 二进制兜底、输入释放、文本/RGBA 剪贴板字段和文件传输确认顺序。它们不能替代真实网关、两台设备、授权弹窗或异网验收。生产接入仍需要部署可信设备目录、配置 `MUMUDESK_ID_SERVER_PUBLIC_KEY`、安装 `websockets`，并将同源 `/api/web/sessions/<id>/signal|relay` WSS 升级反代到 Gateway。页面不会从浏览器输入或猜测设备地址、签名或中继票据。
