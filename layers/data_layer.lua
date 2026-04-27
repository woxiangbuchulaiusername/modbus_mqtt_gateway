--[[
第3层: 数据层 (DataLayer)
职责: 设备数据标准化
功能:
- 设备注册表管理
- 设备类型解析器
- 原始寄存器值 → 结构化数据
]]

local DataLayer = {}
DataLayer.__index = DataLayer

function DataLayer.new(proto_layer, cfg)
    local self = setmetatable({}, DataLayer)
    self.proto = proto_layer
    self.cfg = cfg or CFG
    self.devices = {}
    self.parsers = {}
    return self
end

function DataLayer:register_device(config)
    self.devices[config.addr] = {
        addr = config.addr,
        name = config.name,
        type = config.type,
        registers = config.registers or {}
    }
    log.info("[Layer3]", "Registered device", config.addr, config.name)
end

function DataLayer:register_parser(device_type, parser_func)
    self.parsers[device_type] = parser_func
end

function DataLayer:parse_data(frame)
    local device = self.devices[frame.addr]
    if not device then
        log.warn("[Layer3]", "Unknown device", frame.addr)
        return nil
    end

    local parsed = {
        addr = frame.addr,
        device_name = device.name,
        device_type = device.type,
        timestamp = os.time(),
        values = {}
    }

    if frame.fun == 0x03 or frame.fun == 0x04 then
        local data = frame.data
        if data and #data >= 1 then
            local byte_count = data:byte(1)

            for i = 2, byte_count + 1, 2 do
                if i + 1 <= #data then
                    local value = (data:byte(i) << 8) | data:byte(i + 1)
                    table.insert(parsed.values, value)
                end
            end
        end

        local parser = self.parsers[device.type]
        if parser then
            local ok, result = pcall(parser, parsed.values, device.registers)
            if ok then
                parsed.parsed = result
            end
        end
    end

    return parsed
end

return DataLayer