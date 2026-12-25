# 透過 NordVPN Meshnet 連入 basecamp 容器

Linux 主機啟用 NordVPN Meshnet 後，其他 Meshnet 裝置可以 SSH 到主機本身（TCP 22），
但連 basecamp 容器的 `SSH_PORT`（預設 TCP 2223）會逾時。本文件說明原因與修正方式。

## 原因

封包路徑如下：

1. Meshnet 裝置從 `nordlynx` 介面連到主機的 Meshnet IP（`100.x.x.x`）的 2223。
2. Docker 在 nat `PREROUTING` 把目的地 DNAT 成容器 IP（如 `172.18.0.2:22`），
   封包改走 `FORWARD`，不經 `INPUT`。
3. NordVPN 的 nftables（`table inet nordvpn`）`forward` 鏈會把來源為
   `100.64.0.0/10` 的封包導向 `mesh_peer_to_internet`：該 peer 未開啟
   **Allow Routing** 就丟棄；目的地在私有網段（含 Docker 的 `172.16.0.0/12`）且未開啟
   **Allow Local Network Access** 也丟棄。

因此 Meshnet 的 **Allow Incoming Traffic** 只放行 `INPUT`（連主機本身），管不到被
DNAT 到容器的流量。nftables 中任一 base chain 的 `drop` 都是最終結果，無法在其他
table 以 `accept` 覆蓋。

可用以下指令確認：

```bash
nordvpn meshnet peer list          # 檢查 peer 的 Routing／Local Network Access
sudo nft list table inet nordvpn   # 檢查 forward 與 mesh_peer_to_internet 鏈
```

## 修正方式：Meshnet 流量略過 Docker DNAT

在 nat `PREROUTING` 最前面加入規則，讓 `nordlynx` 進來的 `SSH_PORT` 不做 DNAT。
封包改走 `INPUT`，由 Docker 預設啟用的 `docker-proxy`（監聽 `0.0.0.0:SSH_PORT`）
轉送到容器，並由 NordVPN 的 `mesh_input` 依 Allow Incoming Traffic 放行。
peer 不需開啟 Routing 或 Local Network Access，權限維持最小。

Docker 重新啟動時會把自己的 `DOCKER` jump 重新插到 `PREROUTING` 最前面，所以規則以
systemd 服務管理，並以 `PartOf=docker.service` 跟著 Docker 重新套用。

建立 `/etc/systemd/system/meshnet-docker-bypass.service`：

```ini
# 讓 NordVPN Meshnet 連入 basecamp 的 SSH 不經 Docker DNAT，改由 docker-proxy 經 INPUT 轉送，
# 避免 NordVPN forward 鏈把 Meshnet→Docker 私有網段的封包當成區網存取而丟棄。
[Unit]
Description=Bypass Docker DNAT for NordVPN Meshnet traffic to basecamp SSH
After=docker.service
PartOf=docker.service

[Service]
Type=oneshot
RemainAfterExit=yes
Environment=MESHNET_IFACE=nordlynx
Environment=SSH_PORT=2223
ExecStart=/bin/sh -c 'while iptables -t nat -C PREROUTING -i "$MESHNET_IFACE" -p tcp --dport "$SSH_PORT" -j RETURN 2>/dev/null; do iptables -t nat -D PREROUTING -i "$MESHNET_IFACE" -p tcp --dport "$SSH_PORT" -j RETURN; done; iptables -t nat -I PREROUTING 1 -i "$MESHNET_IFACE" -p tcp --dport "$SSH_PORT" -j RETURN'
ExecStop=/bin/sh -c 'while iptables -t nat -C PREROUTING -i "$MESHNET_IFACE" -p tcp --dport "$SSH_PORT" -j RETURN 2>/dev/null; do iptables -t nat -D PREROUTING -i "$MESHNET_IFACE" -p tcp --dport "$SSH_PORT" -j RETURN; done'

[Install]
WantedBy=docker.service
```

`SSH_PORT` 須與 `container/linux/.env` 的 `SSH_PORT` 一致。`ExecStart` 先移除既有的同一條規則
再插到第一位，重跑不會累積規則。

啟用並確認：

```bash
sudo systemctl daemon-reload
sudo systemctl enable --now meshnet-docker-bypass.service
sudo iptables -t nat -L PREROUTING -n --line-numbers
```

第 1 條應為 `RETURN ... tcp dpt:2223`，排在 `DOCKER` 之前。之後從其他 Meshnet 裝置測試：

```bash
ssh -p 2223 developer@<主機 Meshnet 名稱或 IP>
```

## 注意事項

- 需要 Docker 預設的 userland proxy；若在 `daemon.json` 設定 `"userland-proxy": false`，
  此方式無法運作。
- 經 `docker-proxy` 轉送後，容器看到的來源 IP 為 Docker 網橋閘道（如 `172.18.0.1`），
  而非 Meshnet 裝置 IP。
- 只影響 `nordlynx` 進來的流量；區網或其他介面仍走 Docker 原本的 DNAT。
- 移除方式：

  ```bash
  sudo systemctl disable --now meshnet-docker-bypass.service
  sudo rm /etc/systemd/system/meshnet-docker-bypass.service
  sudo systemctl daemon-reload
  ```

- 替代方案是對 peer 執行 `nordvpn meshnet peer routing allow <peer>` 與
  `nordvpn meshnet peer local allow <peer>`，但會讓該 peer 可經主機存取區網並轉送流量，
  權限較大，不建議。
