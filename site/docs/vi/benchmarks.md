---
title: Hiệu năng
summary: Các engine mất bao lâu trên cùng một model, và khi nào nên dùng --release.
---

## Năm triết gia ăn tối

[examples/philosophers.zig](repo:examples/philosophers.zig): 227.050 trạng thái khác nhau, 864.331 trạng thái được sinh ra. Cả hai engine báo đúng các con số này. Thời gian thực tế, gồm cả khởi động, một worker:

| Engine | Thời gian |
| --- | ---: |
| TLC 2.19 trên bản dịch | 11,0 s |
| tla-zig native, Debug | 2,6 s |
| tla-zig native, `--release` | 0,16 s |

Thời gian của engine native không gồm lần build đầu tiên của bộ kiểm tra, vốn được lưu trong `~/.cache/tla-zig`.

## Code thật

| Model | Số trạng thái khác nhau | Thời gian |
| --- | ---: | ---: |
| two-phase commit, 3 participant, không có lỗi | 161 | 1,1 s |
| two-phase commit, phiếu lặp | 41 | 1,2 s |
| Raft, 3 node, phiếu đến muộn (khoảng 90.000 ô mỗi trạng thái) | 28 | 1,1 s |
| Raft, 5 node, hai leader (`--release`) | 801 | 24 s |

Các thời gian này gồm cả việc build bộ kiểm tra. Với trạng thái chỉ vài giá trị, build chiếm phần lớn; với trạng thái lớn, tìm kiếm chiếm phần lớn.

## Khi nào nên dùng `--release`

Bản Debug kiểm tra mọi phép toán và không inline, nên chậm với model lớn. `--release` build bộ kiểm tra bằng ReleaseSafe: các safety check của Zig vẫn bật, nên panic vẫn được tìm thấy, nhưng stack trace ngắn hơn. Hãy dùng nó khi model mất hơn vài giây.

## Tự đo

[[code]]
