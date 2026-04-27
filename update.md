**Update Summary**

- **项目**: Modbus RTU + MQTT 网关（分层架构）
- **主要修改文件**: `main.lua`, `layers/uart_layer.lua`, `config.lua`, `update.md`

**已完成**

- **扩展模块查找路径**: 在 `main.lua` 启动早期扩展 `package.path`，改善 `require` 行为。
- **配置抽取**: 将内联 `CFG` 提取为 `config.lua`，并在 `main.lua` 使用 `CFG = require("config")`（保留兼容性）。

**快捷建议（概览）**

- 配置模块化：将 `CFG` 放入 `config.lua`，逐步将模块改为接收 `cfg` 参数。
- 环形缓冲：用 head/tail 索引替换当前 `table.remove(...,1)` 的 FIFO 实现。
- 回调最小化：`uart.on` 仅追加字节并 `sys.publish("UART_DATA_RECEIVED")`。

**详细实现说明**

- 配置模块化
   - 说明：创建 `config.lua`，导出配置表；将模块构造改为 `new(cfg)`，避免对全局 `CFG` 的依赖。
   - 影响：需要修改模块的 `new()` 签名和少量调用点。

- 环形缓冲
   - 说明：在 `layers/uart_layer.lua` 中使用固定长度表与 `rx_head`/`rx_tail` 索引实现环形缓冲，读写 O(1)。
   - 接口：实现 `read(count)`, `has_data()`, `clear()`。

- 回调最小化
   - 说明：UART 回调只向缓冲写入字节并发布事件；解析与处理在任务上下文执行以减少中断/回调负担。

- 其他改进
   - 错误处理：初始化返回状态与重试策略。
   - 时间单位：统一并注释 `tx_delay` 与 `sys.wait` 的单位。
   - 日志/看门狗：根据需要补充。

**实现计划（更新）**

1. 抽取 `config.lua`（已完成）。
2. 修改层构造器以接收 `cfg`（下一步建议）。
3. 在 `layers/uart_layer.lua` 中实现环形缓冲并精简回调（优先级高）。
4. 添加测试脚本与运行验证。

**测试建议**

- 在模拟器/开发板上按步骤验证模块加载、UART 接收/发送、MQTT 发布/订阅。

**我可以代劳**

- 实现步骤 2（修改模块构造并更新 `main.lua`）。
- 或 实现步骤 3（环形缓冲与回调优化）。

请回复要我开始的步骤编号（`2` 或 `3`），或说明其他需求。