--[[
第1层: 物理层 (UartLayer)
职责: 串口数据收发
功能:
- UART初始化配置
- 485方向控制（GPIO切换）
- 接收FIFO缓冲区管理
- 字节流按字节缓冲
]]

local UartLayer = {}
UartLayer.__index = UartLayer

function UartLayer.new(cfg)
    local self = setmetatable({}, UartLayer)
    -- ring buffer state
    self.rx_buf = {}
    self.rx_buf_size = (cfg and cfg.modbus and cfg.modbus.rx_buf_size) or 1024
    self.rx_head = 1
    self.rx_tail = 1
    self.rx_count = 0
    self.tx_queue = {}
    self.cfg = cfg or (CFG and {modbus = CFG.modbus}) or {}
    self.uart_id = (self.cfg.modbus and self.cfg.modbus.uart_id) or 1
    self.gpio_485 = (self.cfg.modbus and self.cfg.modbus.gpio_485) or 0
    return self
end

function UartLayer:rb_push(byte)
    if self.rx_count >= self.rx_buf_size then
        -- drop oldest to make space
        self.rx_head = (self.rx_head % self.rx_buf_size) + 1
        self.rx_count = self.rx_count - 1
    end
    self.rx_buf[self.rx_tail] = byte
    self.rx_tail = (self.rx_tail % self.rx_buf_size) + 1
    self.rx_count = self.rx_count + 1
end

function UartLayer:rb_pop()
    if self.rx_count == 0 then return nil end
    local b = self.rx_buf[self.rx_head]
    self.rx_buf[self.rx_head] = nil
    self.rx_head = (self.rx_head % self.rx_buf_size) + 1
    self.rx_count = self.rx_count - 1
    return b
end

function UartLayer:init()
    if uart then
        uart.setup(self.uart_id, (self.cfg.modbus and self.cfg.modbus.baudrate) or 115200, 8, uart.None, uart.OneStopBit)
    end

    if gpio then
        gpio.setup(self.gpio_485, 0, gpio.PUSHPULL)
    end

    if uart and uart.on then
        uart.on(self.uart_id, "receive", function(id, len)
            local data = uart.read(id)
            if data and #data > 0 then
                for i = 1, #data do
                    self:rb_push(data:byte(i))
                end
                sys.publish("UART_DATA_RECEIVED")
            end
        end)
    end

    log.info("[Layer1]", "UartLayer init OK, uart_id=" .. self.uart_id)
end

function UartLayer:send(data)
    if gpio then gpio.set(self.gpio_485, 1) end
    sys.wait(50)
    if uart then uart.write(self.uart_id, data) end
    if self.cfg.modbus and self.cfg.modbus.tx_delay then
        sys.wait(self.cfg.modbus.tx_delay / 1000)
    else
        sys.wait(50)
    end
    if gpio then gpio.set(self.gpio_485, 0) end
end


function UartLayer:read(count)
    local result = {}
    local n = math.min(count or self.rx_count, self.rx_count)
    for i = 1, n do
        local b = self:rb_pop()
        if b then table.insert(result, b) end
    end
    return result
end

function UartLayer:has_data()
    return self.rx_count > 0
end

function UartLayer:clear()
    self.rx_buf = {}
    self.rx_head = 1
    self.rx_tail = 1
    self.rx_count = 0
end

function UartLayer:inject_mock_data(data)
    if data and #data > 0 then
        log.info("[Layer1]", "Inject mock data", data:toHex())
        for i = 1, #data do
            self:rb_push(data:byte(i))
        end
        sys.publish("UART_DATA_RECEIVED")
    end
end

return UartLayer