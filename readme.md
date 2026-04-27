# Modbus RTU + MQTT 网关 V2 - 分层架构版本

## 设计原则

1. **防粘包/丢包**
   - 帧边界识别（通过功能码和数据长度）
   - CRC-16/MODBUS校验
   - 帧间超时检测
   - 缓冲区溢出保护

2. **分层架构**
   - 每层职责单一，不直接依赖其他层
   - 层间通过消息队列通信，实现解耦

3. **数据与数据解耦**
   - 不同设备类型独立解析器
   - 数据批量缓存，减少MQTT开销

---

## 分层架构详解

```
┌─────────────────────────────────────────────────────────────────┐
│                        应用层 (Application)                      │
│                   用户数据/命令处理                              │
├─────────────────────────────────────────────────────────────────┤
│                      第5层: 通信层 (Transport)                   │
│              MQTT连接/订阅/发布/自动重连                          │
├─────────────────────────────────────────────────────────────────┤
│                      第4层: 业务层 (Business)                    │
│          数据缓存/批量处理/轮询调度/命令路由                       │
├─────────────────────────────────────────────────────────────────┤
│                      第3层: 数据层 (Data)                        │
│        设备注册/数据标准化/解析器/设备类型映射                     │
├─────────────────────────────────────────────────────────────────┤
│                      第2层: 协议层 (Protocol)                   │
│    Modbus RTU帧解析/CRC校验/粘包处理/帧封装                      │
├─────────────────────────────────────────────────────────────────┤
│                      第1层: 物理层 (Physical)                   │
│              UART配置/485方向控制/字节流缓冲/FIFO                 │
└─────────────────────────────────────────────────────────────────┘
```

---

## 最近变更

- 将内联配置抽出为 `config.lua`（在启动时通过 `CFG = require("config")` 加载）。
- 使各层构造函数支持通过参数注入配置（例如 `UartLayer.new(cfg)`、`TransportLayer.new(cfg)`），减少对全局 `CFG` 的直接依赖。
- 在 `layers/uart_layer.lua` 中将接收缓冲替换为固定大小的环形缓冲（ring buffer），默认大小 1024 字节，可通过 `config.lua` 配置 `modbus.rx_buf_size` 调整。

## 开发者说明（重要变化）

- 配置现在位于 `config.lua`，推荐通过 `CFG` 统一管理并在实例化各层时传入：

    ```lua
    local cfg = require("config")
    local uart = UartLayer.new(cfg)
    local proto = ProtoLayer.new(uart, cfg)
    local data = DataLayer.new(proto, cfg)
    local biz = BusinessLayer.new(data, cfg)
    local transport = TransportLayer.new(cfg)
    ```

- `UartLayer` 现在使用环形缓冲实现 `read(count)`、`has_data()`、`clear()` 和 `inject_mock_data()`，可在高负载下显著减少内存复制与垃圾回收。

- `TransportLayer` 的 MQTT 初始化与发布会使用传入的 `cfg.mqtt`（兼容原来全局 `CFG`）。


## 每层职责

### 第1层: 物理层 (UartLayer)
- **职责**: 串口数据收发
- **功能**:
  - UART初始化配置
  - 485方向控制（GPIO切换）
  - 接收FIFO缓冲区管理
  - 字节流按字节缓冲

### 第2层: 协议层 (ProtoLayer)
- **职责**: Modbus RTU协议解析
- **功能**:
  - 帧边界识别（地址+功能码+数据长度）
  - CRC-16/MODBUS校验
  - 粘包处理（帧间间隔检测）
  - 丢包处理（缓冲区溢出保护）
  - 帧封装（自动计算CRC）

### 第3层: 数据层 (DataLayer)
- **职责**: 设备数据标准化
- **功能**:
  - 设备注册表管理
  - 设备类型解析器
  - 原始寄存器值 → 结构化数据

### 第4层: 业务层 (BusinessLayer)
- **职责**: 数据缓存和轮询调度
- **功能**:
  - 数据队列管理（FIFO）
  - 批量数据提取
  - 轮询调度（轮询下一个设备）
  - 命令路由

### 第5层: 通信层 (TransportLayer)
- **职责**: MQTT通信
- **功能**:
  - MQTT连接管理
  - 自动重连机制
  - 订阅/发布
  - 命令下发

---

## 防粘包/丢包机制

### 1. 帧边界识别
```
每个Modbus RTU帧格式:
[地址 1字节][功能码 1字节][数据长度 1字节][数据 N字节][CRC低 1字节][CRC高 1字节]

识别过程:
1. 读到地址字节 → 确定从机地址
2. 读到功能码 → 确定操作类型
3. 读到数据长度 → 确定后续数据长度
4. 凑够总长度后 → 验证CRC
```

### 2. CRC校验
```lua
-- CRC-16/MODBUS 算法
local function crc16(data)
    local crc = 0xFFFF
    for i = 1, #data do
        local byte = data:byte(i)
        crc = ((crc >> 8) ~ table[(crc ~ byte) & 0xFF]) & 0xFFFF
    end
    return crc
end
```

### 3. 缓冲区溢出保护
```lua
-- 如果缓冲区超过256字节，自动清空
if #self.rx_buffer > 256 then
    log.warn("[Layer2]", "Buffer overflow, clearing")
    self.rx_buffer = {}
end
```

### 4. 帧间间隔检测
```lua
-- 配置帧间最小间隔
inter_frame_gap = 50  -- ms
```

---

## 消息队列设计

| 事件 | 发布者 | 订阅者 | 用途 |
|------|--------|--------|------|
| `UART_DATA_RECEIVED` | UartLayer | task_modbus_receive | 串口数据到达通知 |
| `DATA_TO_PUBLISH` | task_data_trigger | task_mqtt_publish | 有数据待发布 |
| `TRANSPORT_READY` | TransportLayer | 多个任务 | MQTT连接就绪 |
| `TRANSPORT_CMD` | TransportLayer | task_mqtt_subscribe | 收到服务器命令 |
| `FORCE_POLL` | task_mqtt_subscribe | task_modbus_poll | 强制轮询指定设备 |

---

## 配置说明

### MQTT配置
```lua
CFG.mqtt = {
    host = "150.158.111.14",     -- 服务器地址
    port = 1883,                 -- 端口
    ssl = false,                 -- 是否SSL
    client_id = "modbus_gateway_001",
    user = "user",
    pass = "password",
    pub_topic = "/gateway/data", -- 发布主题
    sub_topic = "/gateway/cmd",  -- 订阅主题
    qos = 1,
    keepalive = 240
}
```

### Modbus配置
```lua
CFG.modbus = {
    uart_id = 2,                 -- 串口ID
    baudrate = 4800,             -- 波特率
    gpio_485 = 30,              -- 485方向控制GPIO
    tx_delay = 50000,            -- 发送延迟(us)
    frame_timeout = 1000,        -- 帧超时(ms)
    inter_frame_gap = 50         -- 帧间隔(ms)
}
```

（可选）环形缓冲大小配置：
```lua
CFG.modbus.rx_buf_size = 1024  -- 接收环形缓冲字节数，默认1024
```

### 业务配置
```lua
CFG.business = {
    poll_interval = 5000,        -- 轮询间隔(ms)
    batch_count = 10,            -- 批量发布数量
    batch_timeout = 10000,       -- 批量超时(ms)
    reconnect_interval = 5000    -- 重连间隔(ms)
}
```

---

## 设备定义示例

```lua
DEVICES_CONFIG = {
    {
        addr = 0x01,
        name = "温湿度计_01",
        type = "sht30",
        registers = {{addr = 0, count = 2}}
    },
    {
        addr = 0x03,
        name = "电表_01",
        type = "power_meter",
        registers = {{addr = 0, count = 4}}
    }
}
```

### 添加自定义解析器
```lua
data_layer:register_parser("power_meter", function(values, regs)
    if #values >= 4 then
        return {
            voltage = values[1] / 10,
            current = values[2] / 100,
            power = (values[3] << 16 | values[4]) / 100
        }
    end
    return nil
end)
```

---

## MQTT数据格式

### 上报数据
```json
{
    "type": "batch",
    "count": 2,
    "timestamp": 1712822400,
    "data": [
        {
            "addr": 1,
            "device_name": "温湿度计_01",
            "device_type": "sht30",
            "timestamp": 1712822400,
            "values": [655, 253],
            "parsed": {
                "humidity": 65.5,
                "temperature": 25.3
            }
        }
    ]
}
```

### 下发命令
```json
// 强制轮询
{"action": "poll_now", "addr": 1}

// 更新配置
{"action": "set_config", "config": {"poll_interval": 3000}}
```

---

## 服务器订阅
```bash
mqttx sub -t "/gateway/data" -h 您的服务器IP -p 1883
```