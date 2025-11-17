# Superlend Take-Home – Gas-Efficient P2P Lending Engine

### Implemented Features
- Bucketed order queues (25 bps granularity) + bitset-ready
- Matching engine with partial fills and strict rate-then-time priority
- Aave mock integration – unmatched funds earn yield automatically
- Cancel/withdraw returns principal + pro-rata accrued yield
- 4 Foundry tests covering full match, partial match, rate priority, and yield
- Gas report included

### Design Choices & Trade-offs
- 25 bps buckets => excellent gas vs rate precision trade-off
- Simple arrays + shift-on-remove => avoids expensive linked lists
- Pro-rata yield calculated on cancel (real aToken-style accrual)
- `matchOrders` bounded by `maxItems` => predictable gas

### Gas Usage (max 10 matches)
- `matchOrders`: 1.0M – 2.2M gas
- `cancelLenderOrder`: ~96k gas

### Run everything
```bash
forge test --gas-report