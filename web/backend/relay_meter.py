"""Report bytes forwarded by a dedicated TCP hbbr to the MuMuDesk console."""

import argparse
import asyncio
import ipaddress
import json
import logging
import os
from pathlib import Path
import socket
import ssl
from urllib.parse import urlsplit
from urllib.request import build_opener, HTTPSHandler, HTTPRedirectHandler, ProxyHandler, Request


class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


class RelayMeter:
    def __init__(self, args):
        self.host = str(ipaddress.IPv4Address(args.bind))
        addr = ipaddress.IPv4Address(self.host)
        if addr.is_loopback or addr.is_unspecified or args.port == args.hbbr_port:
            # The hbbr loopback listener is a management endpoint.
            raise ValueError("需要本机非回环网卡地址与两个不同端口")
        self.port = args.port
        self.hbbr_port = args.hbbr_port
        self.token = os.environ["MUMUDESK_REPORT_TOKEN"]
        self.state = args.state.resolve()
        self.state.parent.mkdir(parents=True, exist_ok=True)
        self.node = args.node
        url = urlsplit(args.console)
        if url.scheme != "https" or not url.hostname or url.username or url.password or url.query or url.fragment:
            raise ValueError("需要 HTTPS 控制台地址")
        self.url = args.console.rstrip("/") + f"/api/relay/nodes/{args.node}/usage"
        tls = ssl.create_default_context(cafile=args.ca)
        self.http = build_opener(ProxyHandler({}), NoRedirect(), HTTPSHandler(context=tls))
        self.total = 0
        if self.state.exists():
            previous = json.loads(self.state.read_text(encoding="utf-8"))
            if previous["url"] != self.url:
                raise ValueError("请为不同节点指定独立计数文件")
            self.total = int(previous["transferred"])

    async def forward(self, reader, writer, count):
        while True:
            chunk = await asyncio.wait_for(reader.read(65536), timeout=90)
            if not chunk:
                return
            writer.write(chunk)
            await writer.drain()
            if count:
                self.total += len(chunk)

    async def accept(self, client, downstream):
        upstream = None
        tasks = []
        try:
            # Always forward to the local hbbr, never to an address from a client.
            relay, upstream = await asyncio.wait_for(
                asyncio.open_connection(self.host, self.hbbr_port), timeout=5)
            tasks = [
                asyncio.create_task(self.forward(client, upstream, False)),
                asyncio.create_task(self.forward(relay, downstream, True)),
            ]
            done, _ = await asyncio.wait(tasks, return_when=asyncio.FIRST_COMPLETED)
            for task in done:
                task.result()
        except (OSError, asyncio.TimeoutError) as exc:
            logging.debug("中转连接结束 %s", type(exc).__name__)
        finally:
            for task in tasks:
                task.cancel()
            if tasks:
                await asyncio.gather(*tasks, return_exceptions=True)
            downstream.close()
            if upstream is not None:
                upstream.close()

    def save(self):
        temporary = self.state.with_suffix(".new")
        temporary.write_text(json.dumps({"url": self.url, "transferred": self.total}), encoding="utf-8")
        temporary.replace(self.state)

    def report(self, total):
        headers = {"Authorization": "Bearer " + self.token, "Content-Type": "application/json"}
        try:
            with socket.create_connection((self.host, self.hbbr_port), timeout=3):
                reachable = True
        except OSError:
            reachable = False
        payload = json.dumps({"transferred": total, "hbbr_reachable": reachable}).encode()
        with self.http.open(Request(self.url, data=payload, headers=headers), timeout=8) as response:
            result = json.load(response)
        if result.get("ok") is not True or result.get("transferred") != total:
            raise ValueError("未确认流量计数")

    async def serve(self):
        async with await asyncio.start_server(self.accept, self.host, self.port):
            try:
                while True:
                    self.save()
                    try:
                        await asyncio.to_thread(self.report, self.total)
                    except (OSError, ValueError) as exc:
                        if getattr(exc, "code", None) in (401, 403, 409):
                            raise RuntimeError("节点已撤回、凭证无效或累计计数回退") from None
                        logging.warning("上报未完成，下次重试 %s", type(exc).__name__)
                    await asyncio.sleep(20)
            finally:
                self.save()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--bind", required=True, help="hbbr 所在网卡的本机 IPv4 地址")
    parser.add_argument("--port", type=int, required=True, help="供客户端连接的独立 TCP 端口")
    parser.add_argument("--hbbr-port", type=int, required=True, help="仅允许本机访问的 hbbr 数据端口")
    parser.add_argument("--console", required=True)
    parser.add_argument("--node", type=int, required=True)
    parser.add_argument("--state", type=Path, required=True, help="此节点专用持久计数文件")
    parser.add_argument("--ca", help="测试控制台的 CA 文件")
    options = parser.parse_args()
    if not all(1024 <= port <= 65535 for port in (options.port, options.hbbr_port)) or options.node < 1:
        parser.error("节点编号或端口无效")
    try:
        asyncio.run(RelayMeter(options).serve())
    except KeyboardInterrupt:
        pass
