---
title: Lỗi tìm thấy trong code thật
summary: Bốn lỗi trong two-phase commit và Raft của TheAlgorithms/Zig, tìm thấy trong các file nguyên bản, cùng những gì tla-zig học được khi kiểm tra code thật.
---

Repo [TheAlgorithms/Zig](https://github.com/TheAlgorithms/Zig) có thư mục `tiger_style` chứa một bản two-phase commit và một bản Raft, viết với rất nhiều `assert`. Chúng được chép nguyên bản vào [tests/realworld/](repo:tests/realworld/) theo giấy phép MIT của chúng. Mỗi lỗi dưới đây đi kèm đúng chuỗi lời gọi gây ra nó, và bạn có thể tái hiện từng lỗi bằng một lệnh.

## Two-phase commit

`two_phase_commit.zig` có một `Coordinator` và vài `Participant`. Harness có một coordinator và ba participant. Các action bắt đầu giao dịch, để từng participant bỏ phiếu commit hoặc abort, ra quyết định, hết giờ, và báo quyết định cho participant.

**Với một mạng "lịch sự", nó đúng.** Mọi tin nhắn được giao một lần và đúng thứ tự: 161 trạng thái khác nhau, không có lỗi.

[[code]]

### Phiếu đến muộn làm coordinator crash

Hãy để mạng giao một phiếu hai lần. Nếu bản thứ hai đến sau khi coordinator đã hết giờ và abort, `recordVote` vi phạm điều kiện đầu vào `assert(self.state == .preparing)` của nó:

[[code]]

Tin nhắn đến muộn là chuyện bình thường trên mạng. Ở đây nó đánh sập coordinator. `recordVote` nên trả về một error, như nó đã làm với phiếu từng thấy, thay vì dùng assert.

### Phiếu thiếu bị đếm hai lần

`recordVote` nhận phiếu `.no_response` và đếm nó vào `votes_received`, nhưng ô của participant đó vẫn là `.no_response`, trông y hệt "chưa bỏ phiếu". Vì vậy participant có thể bỏ phiếu lần nữa, và tổng vượt quá số participant:

[[code]]

Panic là do điều kiện đầu ra `assert(self.votes_received <= self.participant_count)`.

## Raft

`raft_consensus.zig` có một `RaftNode` có thể bắt đầu bầu cử, nhận phiếu và trở thành leader. Mỗi node giữ một log 10.000 mục, nên một trạng thái của ba node có khoảng 90.000 giá trị. File không có code cấp phiếu, nên harness làm việc mà phần xử lý RequestVote của Raft làm: mỗi term một phiếu, và lùi bước khi gặp term cao hơn.

### Trả lời đến muộn làm leader mới crash

Với ba node: node 0 bắt đầu bầu cử, node 1 bầu cho nó, và node 0 trở thành leader với hai phiếu trên ba. Rồi mạng giao lại trả lời của node 1. `receiveVote` vi phạm `assert(self.state == .candidate)`:

[[code]]

### Hai leader trong cùng một term

Lỗi này phá vỡ thuộc tính an toàn chính của Raft. `receiveVote` không nhớ ai đã bầu, nó chỉ đếm. Với năm node và một tin nhắn lặp đến khi node vẫn còn là candidate:

[[code]]

Node 0 và 1 cùng bắt đầu bầu cử cho term 2. Node 0 nhận phiếu từ 2 và 3, và thắng với ba trên năm. Node 1 nhận một phiếu thật từ node 4, và cùng trả lời đó thêm lần nữa, nên cũng thành ba. Cả hai node đều là leader ở term 2. Cách sửa là lưu tập những ai đã bầu, thay vì chỉ một con số.

## Code thật dạy gì cho tla-zig

Kiểm tra các file này cũng làm lộ ra lỗi và chỗ thiếu trong chính tla-zig, tất cả đã được sửa:

- **Trạng thái lớn.** 90.000 giá trị mỗi trạng thái làm tràn stack. Trạng thái có hơn 512 giá trị nay được lưu dưới dạng phần khác biệt so với trạng thái trước.
- **Packed struct.** Các bit set của thư viện chuẩn là packed struct, không lấy được con trỏ tới từng trường. Chúng nay được đọc theo từng trường.
- **Một báo cáo sai từ TLC.** Trong action, TLC khám phá cả hai vế của `\/`, nên bản dịch của `p >= 3 or voted[p] != null` đã tính `voted[3]` và báo một lỗi chỉ số mà Zig không bao giờ gặp. Chạy cả hai engine rồi so sánh đã tìm ra nó. Các điều kiện có thể gây lỗi nay được dịch thành `IF`.
- **Zig thường ngày.** `const assert = std.debug.assert;`, bí danh kiểu, hàm bên trong enum, con trỏ cục bộ như `const node = &nodes[i];` và trường đặt là `undefined` nay đều dịch được sang TLA+.
- **Kích thước.** Việc đọc qua một record đã cập nhật từng lặp lại toàn bộ cập nhật; bản dịch Raft đã giảm từ 11,6 MB TLA+ xuống 770 KB.

## Các lần kiểm tra trước đó

- Bản chuyển sang Zig của DieHard, TwoPhase và MissionariesAndCannibals từ [tlaplus/Examples](https://github.com/tlaplus/Examples) cho cùng số trạng thái khác nhau như TLC trên spec gốc (14, 288, 61) và cùng độ dài trace. Xem [tests/tlaplus/](repo:tests/tlaplus/).
- Ring buffer của TheAlgorithms/Zig, kiểm tra đối chiếu với một hàng đợi đơn giản: 5.856 trạng thái, không có lỗi. Bốn lỗi cố ý cài vào đều được tìm ra sau 3 đến 5 bước.
