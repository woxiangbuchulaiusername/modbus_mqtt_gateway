--[[
Modbus RTU 模拟器 - 用于在没有真实设备时测试代码
功能：
1. 模拟多个Modbus设备的数据
2. 数据有差异（温度、湿度等随时间变化）
3. 模拟可能出现的异常数据
]]

local SIMULATOR_CFG = {
    enabled = true,
    uart_layer = nil,
    mock_interval = 1000,
    error_rate = 0.05,
    empty_rate = 0.02,
    sticky_rate = 0.03,
}

local MOCK_DEVICES = {
    {
        addr = 0x01,
        name = "温湿度计_01",
        type = "sht30",
        base_humidity = 650,
        base_temperature = 253,
        variation = 20,
    },
    {
        addr = 0x02,
        name = "温湿度计_02",
        type = "sht30",
        base_humidity = 580,
        base_temperature = 245,
        variation = 15,
    },
    {
        addr = 0x03,
        name = "温湿度计_03",
        type = "sht30",
        base_humidity = 620,
        base_temperature = 238,
        variation = 18,
    },
    {
        addr = 0x04,
        name = "电表_01",
        type = "power_meter",
        base_voltage = 2200,
        base_current = 500,
        base_power = 1100,
        variation = 10,
    },
    {
        addr = 0x05,
        name = "电表_02",
        type = "power_meter",
        base_voltage = 2210,
        base_current = 300,
        base_power = 660,
        variation = 8,
    },
    {
        addr = 0x06,
        name = "电表_03",
        type = "power_meter",
        base_voltage = 2190,
        base_current = 800,
        base_power = 1750,
        variation = 12,
    }
}

local function calc_crc16_modbus(data)
    local crc = 0xFFFF
    for i = 1, #data do
        local byte = data:byte(i)
        crc = crc ~ byte
        for _ = 1, 8 do
            if (crc & 1) == 1 then
                crc = (crc >> 1) ~ 0xA001
            else
                crc = crc >> 1
            end
        end
    end
    return crc & 0xFFFF
end

math.randomseed(os.time())

local function random_variation(base, range)
    return base + math.random(-range, range)
end

local function generate_mock_frame(device)
    local frame_data = ""

    if device.type == "sht30" then
        local humidity = random_variation(device.base_humidity, device.variation)
        local temperature = random_variation(device.base_temperature, device.variation)
        humidity = math.max(0, math.min(1000, humidity))
        temperature = math.max(-200, math.min(850, temperature))

        frame_data = string.char(
            device.addr,
            0x03,
            0x04,
            (humidity >> 8) & 0xFF,
            humidity & 0xFF,
            (temperature >> 8) & 0xFF,
            temperature & 0xFF
        )
        log.info("[Sim]", string.format("Humidity=%d, Temp=%d", humidity, temperature))

    elseif device.type == "power_meter" then
        local voltage = random_variation(device.base_voltage, device.variation)
        local current = random_variation(device.base_current, math.floor(device.variation / 2))
        local power = random_variation(device.base_power * 100, device.variation * 10)
        voltage = math.max(0, math.min(3000, voltage))
        current = math.max(0, math.min(1000, current))
        power = math.max(0, math.min(99999999, power))

        frame_data = string.char(
            device.addr,
            0x03,
            0x08,
            (voltage >> 8) & 0xFF,
            voltage & 0xFF,
            (current >> 8) & 0xFF,
            current & 0xFF,
            (power >> 24) & 0xFF,
            (power >> 16) & 0xFF,
            (power >> 8) & 0xFF,
            power & 0xFF
        )
        log.info("[Sim]", string.format("Voltage=%d, Current=%d, Power=%d", voltage, current, power))
    end

    local crc = calc_crc16_modbus(frame_data)
    local frame = frame_data .. string.char((crc >> 8) & 0xFF, crc & 0xFF)

    return frame
end

local mock_task_running = false

function start_mock_simulator(uart_layer)
    if not SIMULATOR_CFG.enabled then
        log.info("[Sim]", "Simulator disabled")
        return
    end

    SIMULATOR_CFG.uart_layer = uart_layer
    mock_task_running = true

    log.info("[Sim]", "Simulator started with " .. #MOCK_DEVICES .. " devices")

    sys.taskInit(function()
        local poll_index = 1

        while mock_task_running do
            local device = MOCK_DEVICES[poll_index]
            if device then
                local rand = math.random(1000) / 1000

                if rand < SIMULATOR_CFG.empty_rate then
                    log.warn("[Sim]", "Simulate empty data")

                elseif rand < SIMULATOR_CFG.error_rate + SIMULATOR_CFG.empty_rate then
                    log.warn("[Sim]", "Simulate CRC error")
                    local bad_frame = string.char(device.addr, 0x03, 0x04, 0x00, 0x00, 0xFF, 0xFF)
                    uart_layer.inject_mock_data(uart_layer, bad_frame)

                elseif rand < SIMULATOR_CFG.sticky_rate + SIMULATOR_CFG.error_rate + SIMULATOR_CFG.empty_rate then
                    log.warn("[Sim]", "Simulate sticky frames")
                    local frame1 = generate_mock_frame(device)
                    local next_index = (poll_index % #MOCK_DEVICES) + 1
                    local frame2 = generate_mock_frame(MOCK_DEVICES[next_index])
                    uart_layer.inject_mock_data(uart_layer, frame1 .. frame2)

                else
                    local frame = generate_mock_frame(device)
                    uart_layer.inject_mock_data(uart_layer, frame)
                end
            end

            poll_index = (poll_index % #MOCK_DEVICES) + 1
            sys.wait(SIMULATOR_CFG.mock_interval)
        end
    end)
end

function stop_mock_simulator()
    mock_task_running = false
    log.info("[Sim]", "Simulator stopped")
end

return {
    start = start_mock_simulator,
    stop = stop_mock_simulator,
    MOCK_DEVICES = MOCK_DEVICES
}