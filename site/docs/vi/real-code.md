---
title: Kiểm tra code thật
summary: Import code bạn muốn kiểm tra, rồi viết một harness có các action là những gì thế giới bên ngoài có thể làm với nó.
---

Bạn không phải viết lại code thành model. Một file model có thể `@import` nó, giữ các struct của nó làm trạng thái, và gọi các method của nó từ action. Engine native chạy code thật, nên mọi `assert` trong đó được kiểm tra ở những trạng thái mà test không bao giờ dựng lên.

## Harness

Harness là một file model đặt cạnh code. Nó có ba phần:

1. **Trạng thái**: các thể hiện của những kiểu thật.
2. **Action**: mọi thứ thế giới bên ngoài có thể làm. Lời gọi từ người dùng, tin nhắn từ mạng, hết giờ, crash.
3. **Rule**: những gì phải luôn đúng trên tất cả các thể hiện.

Đây là phần đầu của harness đã tìm ra [hai lỗi](doc:bugs-found#two-phase-commit) trong một bản two-phase commit của TheAlgorithms/Zig:

[[code]]

File đầy đủ là [tests/realworld/tpc_duplicate_vote.zig](repo:tests/realworld/tpc_duplicate_vote.zig).

## Để thế giới làm điều xấu

Với một harness "lịch sự", nơi mọi tin nhắn đến đúng một lần và đúng thứ tự, bản two-phase commit đó đúng: 161 trạng thái khác nhau và không có lỗi. Lỗi xuất hiện ngay khi harness để mạng làm những gì mạng vẫn làm:

[[code]]

Những action nên có:

- một tin nhắn được giao **hai lần**;
- một tin nhắn được giao **muộn**, sau khi hết giờ hoặc sang term mới;
- một tin nhắn **bị mất** (chỉ cần không gọi action đó);
- một **timeout** có thể xảy ra bất cứ lúc nào được phép;
- một node **crash** rồi khởi động lại từ trạng thái đã lưu.

## Code được kiểm tra có thể dùng gì

Engine native kiểm tra mọi code Zig biên dịch được. Trạng thái có thể chứa struct của bạn, mảng struct, và các kiểu của thư viện chuẩn như `std.bit_set.IntegerBitSet`, `std.EnumSet`, `std.EnumArray` và `std.atomic.Value`. Một node Raft với log 10.000 mục vẫn chạy được: trạng thái lớn được lưu dưới dạng phần khác biệt so với trạng thái trước.

## Giữ model nhỏ

Việc tìm kiếm đi qua mọi trạng thái tới được, nên harness quyết định model lớn cỡ nào:

- ba participant hoặc ba node là đủ tìm phần lớn lỗi; đôi khi cần năm cho lỗi về quorum;
- chặn term, bộ đếm và số lần thử lại bằng điều kiện (`if (nodes[c].current_term >= 3) return;`);
- dùng `u2` và enum cho tham số.

Với trạng thái lớn, hãy build bộ kiểm tra bằng `--release`. Thường nhanh hơn mười lần.

## Kiểm tra bằng cả TLC

Bản dịch TLA+ chỉ đọc một file. Để kiểm tra code thật với `--engine both`, hãy dán nó lên trên harness trong cùng một file. Model two-phase commit và Raft 3 node dịch được theo cách đó, và TLC khớp với engine native ở từng kết quả. Xem [Bản dịch TLA+ hỗ trợ những gì](doc:tla-translation).
