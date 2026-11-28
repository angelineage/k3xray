# K3 Xray

给 ASUS RT-AC86U / K3（armv7l，Koolshare Merlin 384/386）做的 Xray 代理插件，
以梅林软件中心插件的形式安装，面板地址 `Module_k3xray.asp`。

当前版本 **0.5.4**。

## 两种工作模式

| 模式 | 做法 | 适用 |
| --- | --- | --- |
| 网关透明代理 | 防火墙接管，客户端不用填代理 | 本机作主路由 |
| 仅 SOCKS | 只监听 `0.0.0.0:11860`（SOCKS5 无认证） | AP / 中继模式，或只想让部分设备走代理 |

> 「代理本机流量」是网关模式下的 OUTPUT 链劫持开关，SOCKS 模式下没有落点，
> 面板上会置灰。

## 目录结构

```
k3xray/            插件主体（脚本、内核 xray、smartdns、规则、默认 data）
res/               前端 JS 与图片
scripts/           软件中心 API 与卸载脚本
webs/              Module_k3xray.asp 面板
jffs/scripts/      开机自启脚本
install.sh         离线安装脚本
dist/              打包好的离线安装包与说明
```

## 安装

软件中心 → 离线安装 → 上传 `dist/k3xray-offline-install-0.5.4.tar.gz`。

安装脚本会保留 `/koolshare/k3xray/data`（节点、订阅、设置），只覆盖程序文件，
结束后自动重启插件。

## 0.5.4 变更

- 内核文件名 `xray-xwt` → `xray`，进程名与插件名一致。
- 运行状态新增最近 60 秒趋势图：CPU + 内存一张、上行 + 下行一张。
  历史缓冲与绘制全部在浏览器完成，路由器只出原来那 1Hz 样本。
- CPU、内存改为按整个插件统计（Xray + SmartDNS + 采样守护）。
- 计数器跳变造成的单帧假尖峰（如 478 Mbps）不再绘制，也不计入峰值。
- 工作模式区域精简，SOCKS 模式下「代理本机流量」置灰。
- 修复 install.sh 的权限顺序错误：原来 `chmod 644 *.sh` 排在 755 之后，
  装完 `control.sh` 不可执行，插件无法启停。

## 注意

- 仓库内的 `k3xray/data` 是空白模板（无节点、无订阅、无凭据），
  仅在首次安装时写入。
- 脚本必须保持 LF 换行（见 `.gitattributes`），CRLF 会让设备上的 sh 报错。
