-- 测试分层模块加载
print("Testing layer modules...")

local success, err

-- 测试uart_layer
success, err = pcall(require, "layers.uart_layer")
if success then
    print("✓ uart_layer loaded")
else
    print("✗ uart_layer failed:", err)
end

-- 测试proto_layer
success, err = pcall(require, "layers.proto_layer")
if success then
    print("✓ proto_layer loaded")
else
    print("✗ proto_layer failed:", err)
end

-- 测试data_layer
success, err = pcall(require, "layers.data_layer")
if success then
    print("✓ data_layer loaded")
else
    print("✗ data_layer failed:", err)
end

-- 测试business_layer
success, err = pcall(require, "layers.business_layer")
if success then
    print("✓ business_layer loaded")
else
    print("✗ business_layer failed:", err)
end

-- 测试transport_layer
success, err = pcall(require, "layers.transport_layer")
if success then
    print("✓ transport_layer loaded")
else
    print("✗ transport_layer failed:", err)
end

print("\nTest completed")