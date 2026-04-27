--[[
Modbus RTU + MQTT 网关 - 分层架构版本
设计原则：
1. 防粘包/丢包：帧边界识别 + CRC校验 + 超时机制
2. 分层架构：物理层 -> 协议层 -> 数据层 -> 业务层 -> 通信层
3. 数据解耦：层级间通过消息队列通信，不直接依赖
]]

PROJECT = "modbus_mqtt_gateway_v3"
VERSION = "001.000.000"

_G.sys = require("sys")

-- Ensure Lua can find modules in project and layers directory
pcall(function()
    if package and package.path then
        package.path = package.path .. ";./?.lua;./?/init.lua;./layers/?.lua;./layers/?/init.lua"
    end
end)

if rtos.bsp() == "EC618" and pm and pm.PWK_MODE then
    pm.power(pm.PWK_MODE, false)
end

local mock_simulator = require("mock_simulator")

--============= 分层架构 =============
-- 第1层: 物理层 (UART)        - 串口数据收发
-- 第2层: 协议层 (Modbus RTU)  - 帧解析/CRC校验/粘包处理
-- 第3层: 数据层 (Device)      - 设备数据标准化
-- 第4层: 业务层 (Business)     - 数据缓存/批量处理
-- 第5层: 通信层 (MQTT)        - 数据上传/命令下发

-- Load configuration from separate module for easier testing and reuse
CFG = require("config")

-- 导入分层架构模块
local UartLayer = require("uart_layer")
local ProtoLayer = require("proto_layer")
local DataLayer = require("data_layer")
local BusinessLayer = require("business_layer")
local TransportLayer = require("transport_layer")
local AlertLayer = require("alert_layer")

--============= 任务定义 =============
local uart_layer, proto_layer, data_layer, biz_layer, transport_layer, alert_layer
local poll_pending = false

local function task_modbus_receive()
    log.info("[Task]", "Modbus receive task started")
    while true do
        sys.waitUntil("UART_DATA_RECEIVED", 1000)

        while uart_layer:has_data() do
            local frame = proto_layer:parse_frame()
            if frame then
                poll_pending = false
                local parsed = data_layer:parse_data(frame)
                if parsed then
                    biz_layer:enqueue(parsed)
                    -- 检测告警
                    if alert_layer then
                        alert_layer:check_alerts(parsed)
                    end
                end
            end
        end
    end
end

local function task_modbus_poll()
    log.info("[Task]", "Modbus poll task started")

    while true do
        if transport_layer:is_ready() and not poll_pending then
            local poll = biz_layer:get_next_poll()
            if poll then
                poll_pending = true
                local req = proto_layer:encode_request(poll.addr, poll.fun, poll.start_addr, poll.count)
                uart_layer:send(req)
                log.info("[Task]", "Poll sent", string.format("addr=%02X reg=%d cnt=%d", poll.addr, poll.start_addr, poll.count))
            end
        end

        sys.wait(CFG.business.poll_interval)
    end
end

local function task_mqtt_publish()
    sys.waitUntil("TRANSPORT_READY")
    log.info("[Task]", "MQTT publish task started")

    while true do
        sys.waitUntil("DATA_TO_PUBLISH", CFG.business.batch_timeout)

        if biz_layer:has_data() then
            local batch = biz_layer:get_batch(CFG.business.batch_count)

            if batch and #batch > 0 then
                local payload = json.encode({
                    type = "batch",
                    count = #batch,
                    timestamp = os.time(),
                    data = batch
                })

                transport_layer:publish(CFG.mqtt.pub_topic, payload)
            end
        end
    end
end

local function task_mqtt_subscribe()
    sys.waitUntil("TRANSPORT_READY")
    log.info("[Task]", "MQTT subscribe task started")

    while true do
        local ret, topic, payload = sys.waitUntil("TRANSPORT_CMD")
        if ret and payload then
            local ok, cmd = pcall(json.decode, payload)
            if ok and cmd then
                log.info("[Task]", "Received cmd", json.encode(cmd))

                if cmd.action == "poll_now" then
                    sys.publish("FORCE_POLL", cmd.addr)
                elseif cmd.action == "set_config" then
                    log.info("[Task]", "Update config", json.encode(cmd.config))
                end
            end
        end
    end
end

local function task_data_trigger()
    log.info("[Task]", "Data trigger task started")

    while true do
        if biz_layer:has_data() and transport_layer:is_ready() then
            sys.publish("DATA_TO_PUBLISH")
        end
        sys.wait(100)
    end
end

--============= 设备定义 =============
local DEVICES_CONFIG = {
    {
        addr = 0x01,
        name = "温湿度计_01",
        type = "sht30",
        registers = {{addr = 0, count = 2}}
    },
    {
        addr = 0x02,
        name = "温湿度计_02",
        type = "sht30",
        registers = {{addr = 0, count = 2}}
    },
    {
        addr = 0x03,
        name = "温湿度计_03",
        type = "sht30",
        registers = {{addr = 0, count = 2}}
    },
    {
        addr = 0x04,
        name = "电表_01",
        type = "power_meter",
        registers = {{addr = 0, count = 4}}
    },
    {
        addr = 0x05,
        name = "电表_02",
        type = "power_meter",
        registers = {{addr = 0, count = 4}}
    },
    {
        addr = 0x06,
        name = "电表_03",
        type = "power_meter",
        registers = {{addr = 0, count = 4}}
    }
}

local function init_data_parsers()
    data_layer:register_parser("sht30", function(values, regs)
        if values and #values >= 2 then
            return {
                humidity = values[1] / 10,
                temperature = values[2] / 10
            }
        end
        return nil
    end)

    data_layer:register_parser("power_meter", function(values, regs)
        if values and #values >= 4 then
            return {
                voltage = values[1] / 10,
                current = values[2] / 100,
                power = (values[3] << 16 | values[4]) / 100
            }
        end
        return nil
    end)
end

local function init_alert_rules()
    -- 温湿度计告警规则
    for addr = 1, 3 do
        -- 温度超阈值告警
        alert_layer:register_rule({
            device_id = addr,
            name = "温度过高告警",
            param = "temperature",
            condition = "threshold",
            operator = ">",
            value = 30,
            level = "error"
        })
        
        alert_layer:register_rule({
            device_id = addr,
            name = "温度过低告警",
            param = "temperature",
            condition = "threshold",
            operator = "<",
            value = 0,
            level = "warning"
        })
        
        -- 湿度超阈值告警
        alert_layer:register_rule({
            device_id = addr,
            name = "湿度过高告警",
            param = "humidity",
            condition = "threshold",
            operator = ">",
            value = 80,
            level = "warning"
        })
        
        -- 温度突变告警
        alert_layer:register_rule({
            device_id = addr,
            name = "温度突变告警",
            param = "temperature",
            condition = "mutation",
            value = 5,
            level = "warning"
        })
    end
    
    -- 电表告警规则
    for addr = 4, 6 do
        -- 电压超阈值告警
        alert_layer:register_rule({
            device_id = addr,
            name = "电压过高告警",
            param = "voltage",
            condition = "threshold",
            operator = ">",
            value = 240,
            level = "error"
        })
        
        alert_layer:register_rule({
            device_id = addr,
            name = "电压过低告警",
            param = "voltage",
            condition = "threshold",
            operator = "<",
            value = 198,
            level = "warning"
        })
        
        -- 电流超阈值告警
        alert_layer:register_rule({
            device_id = addr,
            name = "电流过载告警",
            param = "current",
            condition = "threshold",
            operator = ">",
            value = 10,
            level = "error"
        })
        
        -- 功率突变告警
        alert_layer:register_rule({
            device_id = addr,
            name = "功率突变告警",
            param = "power",
            condition = "mutation",
            value = 500,
            level = "warning"
        })
    end
    
    log.info("[Alert]", "Initialized alert rules")
end

--============= 主入口 =============
sys.taskInit(function()
    log.info("========== Modbus MQTT Gateway V3 ==========")

    uart_layer = UartLayer.new(CFG)
    proto_layer = ProtoLayer.new(uart_layer, CFG)
    data_layer = DataLayer.new(proto_layer, CFG)
    biz_layer = BusinessLayer.new(data_layer, CFG)
    transport_layer = TransportLayer.new(CFG)
    alert_layer = AlertLayer.new(CFG, transport_layer)

    for _, dev in ipairs(DEVICES_CONFIG) do
        data_layer:register_device(dev)
    end
    init_data_parsers()
    init_alert_rules()

    uart_layer:init()
    transport_layer:init()

    mock_simulator.start(uart_layer)

    sys.taskInit(task_modbus_receive)
    sys.taskInit(task_mqtt_publish)
    sys.taskInit(task_mqtt_subscribe)
    sys.taskInit(task_data_trigger)

    log.info("========== Gateway Started (Mock Mode) ==========")
end)

sys.run()