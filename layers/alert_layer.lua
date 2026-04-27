--[[
告警规则引擎
功能：
1. 管理告警规则配置
2. 检测超阈值告警
3. 检测突变告警
4. 触发本地DO输出
5. 触发远程Trap/消息推送
]]

local AlertLayer = {}
AlertLayer.__index = AlertLayer

function AlertLayer.new(cfg, transport_layer)
    local self = setmetatable({}, AlertLayer)
    self.cfg = cfg
    self.transport_layer = transport_layer
    self.rules = {}
    self.alerts = {}
    self.device_history = {}
    self.last_alerts = {}
    return self
end

-- 注册告警规则
function AlertLayer:register_rule(rule)
    if rule and rule.device_id and rule.condition then
        if not self.rules[rule.device_id] then
            self.rules[rule.device_id] = {}
        end
        table.insert(self.rules[rule.device_id], rule)
        log.info("[Alert]", "Registered rule for device", rule.device_id, rule.name)
    end
end

-- 检测告警
function AlertLayer:check_alerts(device_data)
    local alerts = {}
    local device_id = device_data.addr
    
    -- 更新设备历史数据
    self:update_device_history(device_data)
    
    -- 检查该设备的所有规则
    if self.rules[device_id] then
        for _, rule in ipairs(self.rules[device_id]) do
            local alert = self:evaluate_rule(rule, device_data)
            if alert then
                table.insert(alerts, alert)
            end
        end
    end
    
    -- 处理检测到的告警
    for _, alert in ipairs(alerts) do
        self:handle_alert(alert)
    end
    
    return alerts
end

-- 更新设备历史数据
function AlertLayer:update_device_history(device_data)
    local device_id = device_data.addr
    if not self.device_history[device_id] then
        self.device_history[device_id] = {}
    end
    
    -- 保留最近5条数据用于突变检测
    table.insert(self.device_history[device_id], 1, device_data)
    if #self.device_history[device_id] > 5 then
        table.remove(self.device_history[device_id], 6)
    end
end

-- 评估规则
function AlertLayer:evaluate_rule(rule, device_data)
    local alert = nil
    
    -- 检查阈值告警
    if rule.condition == "threshold" then
        local value = device_data.values[rule.param]
        if value then
            if rule.operator == ">" and value > rule.value then
                alert = self:create_alert(rule, device_data, value)
            elseif rule.operator == "<" and value < rule.value then
                alert = self:create_alert(rule, device_data, value)
            elseif rule.operator == "==" and value == rule.value then
                alert = self:create_alert(rule, device_data, value)
            end
        end
    
    -- 检查突变告警
    elseif rule.condition == "mutation" then
        local value = device_data.values[rule.param]
        if value and #self.device_history[device_id] >= 2 then
            local prev_value = self.device_history[device_id][2].values[rule.param]
            if prev_value then
                local diff = math.abs(value - prev_value)
                if diff > rule.value then
                    alert = self:create_alert(rule, device_data, value, prev_value)
                end
            end
        end
    end
    
    return alert
end

-- 创建告警
function AlertLayer:create_alert(rule, device_data, current_value, prev_value)
    local alert_id = string.format("%d_%s_%d", device_data.addr, rule.param, os.time())
    
    -- 去重：避免相同告警重复触发
    local last_alert_key = string.format("%d_%s", device_data.addr, rule.param)
    local last_alert = self.last_alerts[last_alert_key]
    if last_alert and os.time() - last_alert.time < 60 then -- 1分钟内不重复
        return nil
    end
    
    local alert = {
        id = alert_id,
        device_id = device_data.addr,
        device_name = device_data.device_name,
        device_type = device_data.device_type,
        rule_name = rule.name,
        param = rule.param,
        condition = rule.condition,
        current_value = current_value,
        prev_value = prev_value,
        threshold = rule.value,
        timestamp = os.time(),
        level = rule.level or "warning",
        message = self:format_alert_message(rule, device_data, current_value, prev_value)
    }
    
    self.last_alerts[last_alert_key] = {
        time = os.time(),
        alert = alert
    }
    
    return alert
end

-- 格式化告警消息
function AlertLayer:format_alert_message(rule, device_data, current_value, prev_value)
    local msg = string.format("%s - %s", device_data.device_name, rule.name)
    
    if rule.condition == "threshold" then
        msg = msg .. string.format(" 阈值告警: %s %s %s", 
            rule.param, rule.operator, rule.value)
        msg = msg .. string.format(" 当前值: %s", current_value)
    elseif rule.condition == "mutation" then
        msg = msg .. string.format(" 突变告警: %s 变化超过 %s", 
            rule.param, rule.value)
        msg = msg .. string.format(" 从 %s 变为 %s", prev_value, current_value)
    end
    
    return msg
end

-- 处理告警
function AlertLayer:handle_alert(alert)
    -- 记录告警
    table.insert(self.alerts, 1, alert)
    if #self.alerts > 100 then
        table.remove(self.alerts, 101)
    end
    
    log.info("[Alert]", alert.message)
    
    -- 触发本地DO输出
    self:trigger_local_output(alert)
    
    -- 触发远程Trap/消息推送
    self:trigger_remote_notification(alert)
end

-- 触发本地DO输出
function AlertLayer:trigger_local_output(alert)
    -- 这里可以添加本地DO输出逻辑
    -- 例如：控制GPIO输出
    log.info("[Alert]", "Triggering local DO output for alert", alert.id)
end

-- 触发远程Trap/消息推送
function AlertLayer:trigger_remote_notification(alert)
    if self.transport_layer and self.transport_layer:is_ready() then
        local payload = json.encode({
            type = "alert",
            alert = alert
        })
        
        local topic = self.cfg.mqtt.alert_topic or "/gateway/alert"
        self.transport_layer:publish(topic, payload)
        log.info("[Alert]", "Sent remote notification", alert.id)
    end
end

-- 获取告警历史
function AlertLayer:get_alerts(limit)
    limit = limit or 50
    return {unpack(self.alerts, 1, limit)}
end

-- 清除告警
function AlertLayer:clear_alert(alert_id)
    for i, alert in ipairs(self.alerts) do
        if alert.id == alert_id then
            table.remove(self.alerts, i)
            return true
        end
    end
    return false
end

-- 清除所有告警
function AlertLayer:clear_all_alerts()
    self.alerts = {}
    self.last_alerts = {}
    log.info("[Alert]", "Cleared all alerts")
end

return AlertLayer