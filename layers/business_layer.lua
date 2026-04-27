--[[
第4层: 业务层 (BusinessLayer)
职责: 数据缓存和批量处理
功能:
- 数据队列管理（FIFO）
- 批量数据提取
- 轮询调度（轮询下一个设备）
- 命令路由
]]

local BusinessLayer = {}
BusinessLayer.__index = BusinessLayer

function BusinessLayer.new(data_layer, cfg)
    local self = setmetatable({}, BusinessLayer)
    self.data = data_layer
    self.cfg = cfg or CFG
    self.data_queue = {}
    self.pending_polls = {}
    self.polling_index = 0
    return self
end

function BusinessLayer:enqueue(data)
    table.insert(self.data_queue, data)
    log.info("[Layer4]", "Enqueue", data.device_name, #self.data_queue)
end

function BusinessLayer:get_batch(max_count)
    local batch = {}
    local count = math.min(max_count, #self.data_queue)
    for i = 1, count do
        table.insert(batch, table.remove(self.data_queue, 1))
    end
    return batch
end

function BusinessLayer:has_data()
    return #self.data_queue > 0
end

function BusinessLayer:get_next_poll()
    local devices = {}
    for _, dev in pairs(self.data.devices) do
        table.insert(devices, dev)
    end

    if #devices == 0 then return nil end

    self.polling_index = (self.polling_index % #devices) + 1
    local device = devices[self.polling_index]

    if device.registers and device.registers[1] then
        return {
            addr = device.addr,
            fun = 0x03,
            start_addr = device.registers[1].addr,
            count = device.registers[1].count
        }
    end
    return nil
end

return BusinessLayer