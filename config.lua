-- Config module for modbus_mqtt_gateway_v3
local CFG = {
    mqtt = {
        host = "150.158.111.14",
        port = 1883,
        ssl = false,
        client_id = "modbus_gateway_001",
        user = "user",
        pass = "password",
        pub_topic = "/gateway/data",
        sub_topic = "/gateway/cmd",
        alert_topic = "/gateway/alert",
        qos = 1,
        keepalive = 240
    },
    modbus = {
        uart_id = 2,
        baudrate = 4800,
        gpio_485 = 30,
        tx_delay = 50000,
        frame_timeout = 1000,
        inter_frame_gap = 50
    },
    business = {
        poll_interval = 5000,
        batch_count = 10,
        batch_timeout = 10000,
        reconnect_interval = 5000
    }
}

return CFG
