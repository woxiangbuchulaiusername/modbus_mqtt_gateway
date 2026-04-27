--[[
第2层: 协议层 (ProtoLayer)
职责: Modbus RTU协议解析
功能:
- 帧边界识别（地址+功能码+数据长度）
- CRC-16/MODBUS校验
- 粘包处理（帧间间隔检测）
- 丢包处理（缓冲区溢出保护）
- 帧封装（自动计算CRC）
]]

local ProtoLayer = {}
ProtoLayer.__index = ProtoLayer

function ProtoLayer.new(uart_layer, cfg)
    local self = setmetatable({}, ProtoLayer)
    self.uart = uart_layer
    self.cfg = cfg or CFG
    self.rx_buffer = {}
    self.crc16_table = self:make_crc16_table()
    return self
end

function ProtoLayer:make_crc16_table()
    local t = {}
    for i = 0, 255 do
        local crc = i
        for j = 1, 8 do
            if (crc & 1) == 1 then
                crc = (crc >> 1) ~ 0xA001
            else
                crc = crc >> 1
            end
        end
        t[i] = crc
    end
    return t
end

function ProtoLayer:crc16(data)
    local crc = 0xFFFF
    for i = 1, #data do
        local byte = data:byte(i)
        crc = ((crc >> 8) ~ self.crc16_table[(crc ~ byte) & 0xFF]) & 0xFFFF
    end
    return crc
end

function ProtoLayer:verify_crc(data)
    if #data < 5 then return false end
    local payload_crc = (data:byte(#data - 1) << 8) | data:byte(#data)
    local calc_crc = self:crc16(data:sub(1, #data - 2))
    return payload_crc == calc_crc
end

function ProtoLayer:parse_frame()
    local bytes = self.uart:read(256)
    if #bytes == 0 then return nil end

    for _, byte in ipairs(bytes) do
        table.insert(self.rx_buffer, byte)

        if #self.rx_buffer >= 5 then
            local function get_buffer_str(start, len)
                local s = {}
                for i = start, math.min(start + len - 1, #self.rx_buffer) do
                    s[i - start + 1] = string.char(self.rx_buffer[i])
                end
                return table.concat(s)
            end

            local function get_byte(idx)
                return self.rx_buffer[idx] or 0
            end

            local addr = get_byte(1)
            local fun = get_byte(2)

            local expected_len = 5
            if fun == 0x03 or fun == 0x04 then
                if #self.rx_buffer >= 5 then
                    expected_len = 5 + get_byte(3)
                    if #self.rx_buffer >= expected_len then
                        local frame = get_buffer_str(1, expected_len)
                        for i = 1, expected_len do
                            table.remove(self.rx_buffer, 1)
                        end

                        if self:verify_crc(frame) then
                            log.info("[Layer2]", "Valid frame", frame:toHex())
                            return self:decode_frame(frame)
                        else
                            log.warn("[Layer2]", "CRC error", frame:toHex())
                        end
                    end
                end
            elseif fun == 0x06 or fun == 0x10 then
                if #self.rx_buffer >= 8 then
                    expected_len = 8
                    local frame = get_buffer_str(1, expected_len)
                    for i = 1, expected_len do
                        table.remove(self.rx_buffer, 1)
                    end

                    if self:verify_crc(frame) then
                        log.info("[Layer2]", "Write ACK frame", frame:toHex())
                        return self:decode_frame(frame)
                    end
                end
            else
                table.remove(self.rx_buffer, 1)
            end

            if #self.rx_buffer > 256 then
                log.warn("[Layer2]", "Buffer overflow, clearing")
                self.rx_buffer = {}
            end
        end
    end

    return nil
end

function ProtoLayer:decode_frame(frame)
    return {
        raw = frame,
        addr = frame:byte(1),
        fun = frame:byte(2),
        data = #frame > 3 and frame:sub(3, #frame - 2) or ""
    }
end

function ProtoLayer:encode_request(addr, fun, start_addr, count)
    local data = string.char(addr, fun, (start_addr >> 8) & 0xFF, start_addr & 0xFF, (count >> 8) & 0xFF, count & 0xFF)
    local crc = self:crc16(data)
    return data .. string.char((crc >> 8) & 0xFF, crc & 0xFF)
end

return ProtoLayer