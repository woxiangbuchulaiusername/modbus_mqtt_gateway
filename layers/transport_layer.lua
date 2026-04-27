--[[
第5层: 通信层 (TransportLayer)
职责: MQTT数据传输
功能:
- MQTT连接管理
- 自动重连机制
- 订阅/发布
- 命令下发
]]

local TransportLayer = {}
TransportLayer.__index = TransportLayer

function TransportLayer.new(cfg)
    local self = setmetatable({}, TransportLayer)
    self.client = nil
    self.connected = false
    self.cfg = cfg or CFG
    return self
end

function TransportLayer:init()
    if mqtt == nil then
        log.warn("[Layer5]", "mqtt lib not available, running in simulation mode")
        self.connected = true
        sys.publish("TRANSPORT_READY")
        return true
    end

    local mqtt_cfg = self.cfg and self.cfg.mqtt or CFG and CFG.mqtt
    self.client = mqtt.create(nil, mqtt_cfg.host, mqtt_cfg.port, mqtt_cfg.ssl)
    self.client:auth(mqtt_cfg.client_id, mqtt_cfg.user, mqtt_cfg.pass)
    self.client:autoreconn(true, 3000)
    self.client:keepalive(mqtt_cfg.keepalive)

    self.client:on(function(client, event, data, payload)
        if event == "conack" then
            self.connected = true
            log.info("[Layer5]", "MQTT connected")
            client:subscribe(CFG.mqtt.sub_topic)
            sys.publish("TRANSPORT_READY")
        elseif event == "recv" then
            log.info("[Layer5]", "MQTT cmd", data, payload)
            sys.publish("TRANSPORT_CMD", data, payload)
        elseif event == "disconnect" then
            self.connected = false
            log.warn("[Layer5]", "MQTT disconnected")
        end
    end)

    self.client:connect()
    return true
end

function TransportLayer:publish(topic, payload, qos)
    if not self.connected or not self.client then
        log.warn("[Layer5]", "Not connected, cannot publish")
        return false
    end

    local mqtt_cfg = self.cfg and self.cfg.mqtt or CFG and CFG.mqtt
    local pkgid = self.client:publish(topic, payload, qos or (mqtt_cfg and mqtt_cfg.qos) )
    log.info("[Layer5]", "Published", topic, #payload, "bytes")
    return true
end

function TransportLayer:is_ready()
    return self.connected
end

return TransportLayer