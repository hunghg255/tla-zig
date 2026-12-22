---
title: Dùng trong zig build test
summary: Engine native cũng là một module Zig. Kiểm tra model ngay trong test, và làm build thất bại khi một rule vỡ.
---

## Thêm dependency

[[code]]

Rồi import module `tla` trong `build.zig`:

[[code]]

## Kiểm tra model trong test

[[code]]

`expectPass` làm test thất bại nếu model không đạt. Trong test, một panic trong model làm test thất bại với stack trace quen thuộc của Zig; còn CLI thì báo kèm các bước dẫn tới nó.

## Xem kết quả chi tiết

`tla.check` trả về kết quả, nên test cũng có thể mong đợi một lỗi:

[[code]]

| Trường của `Outcome` | Ý nghĩa |
| --- | --- |
| `verdict` | `.pass`, `.invariant`, `.panic`, `.property` hoặc `.incomplete` |
| `name` | rule hoặc thuộc tính bị vỡ |
| `distinct` | số trạng thái khác nhau tìm được |
| `generated` | số trạng thái được sinh ra |
| `trace_len` | số trạng thái trong phản ví dụ, 0 nếu đạt |
| `depth` | độ sâu của việc tìm kiếm |

| Trường của `Options` | Mặc định |
| --- | --- |
| `max_states` | 1.000.000 |
| `any_vars` | các biến trạng thái bắt đầu từ mọi giá trị, giống `= undefined` trong CLI |
| `model_name` | `"model"`, dùng trong báo cáo |
| `stats` | `true`: in các dòng số liệu |

`check` khôi phục các biến của model khi chạy xong, nên các test sau vẫn thấy giá trị ban đầu.

## Trong CI

Mã thoát của CLI dùng được trong mọi hệ thống CI. Workflow của chính repo này chạy mọi model trên cả hai engine:

[[code]]
