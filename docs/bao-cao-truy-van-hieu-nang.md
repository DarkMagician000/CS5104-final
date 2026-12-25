# TV2 — Truy vấn & hiệu năng (bản nháp)

> **Bản nháp cũ (3 máy, số đo 2026-11-17).** Hệ nay chạy trên 2 máy và đã đo lại ngày 24–25/12/2026. Số liệu và cách giải thích chính thức nằm ở [`bao-cao/bao-cao.pdf`](bao-cao/bao-cao.pdf); riêng N3: mỗi vòng tăng 35 ms, 13 vòng ≈ 455 ms, không còn là 390 ms.

Gồm 4 phần:
- **A. Nội dung đưa vào báo cáo PDF** (~3 trang): cách trả lời Q1–Q5, giải thích **N2** và **N3** theo đúng yêu cầu Mục 5 của đề.
- B. Dàn ý slide · C. Kịch bản demo D3–D6 · D. Câu hỏi vấn đáp — **chỉ để TV2 chuẩn bị, không đưa vào PDF**.

Nguồn số liệu:
- `results/results.csv`, `results/explain/*.txt`: đo bằng `make bench` trên 3 máy lab, 2026-11-17.
- Bảng 4 cách viết Q2 (A.3): đo thủ công 2026-11-17, ghi trong `NOTES.md` mục T6, **chưa có file trong `results/`** (xem mục "Đo thêm" ở cuối).
- Số nào là ước tính hoặc suy luận thì ghi rõ.

Lưu ý của đề: "Mã SQL đầy đủ để trong GitHub, không chép vào báo cáo" → báo cáo chỉ trích vài dòng EXPLAIN, không chép câu SQL.

---

## A. Báo cáo — Mục "Truy vấn phân tán và hiệu năng (N2, N3)"

### A.1. Trạm trung tâm trả lời Q1–Q5 như thế nào

Trạm trung tâm `tayninh` dùng `postgres_fdw` (`scripts/link.sh`):
- 3 foreign server `hcm`, `cantho`, `dongnai` với hai tuỳ chọn:
  - `fetch_size 10000`: mặc định mỗi lần FETCH lấy 100 dòng, mỗi lần tốn 1 vòng khứ hồi (giáo trình §1.4.2). Với 10000, mọi truy vấn của đề chỉ cần 1–2 lần FETCH mỗi trạm.
  - `async_capable`: phần lấy dữ liệu của các nhánh UNION ALL gửi tới các trạm xa **song song** (Async Foreign Scan, §3.4.4).
- Bảng của mỗi trạm xa được import vào schema cùng tên (`hcm.visit`, …); 8 view `all_<bảng>` = bảng cục bộ UNION ALL 3 bảng ngoại.

Quy tắc viết truy vấn:
- Chỉ lọc **một** bảng bị chia → dùng `all_*`; planner đẩy điều kiện lọc vào từng nhánh, postgres_fdw gửi điều kiện sang trạm xa.
- Cần **nối** các bảng bị chia → mỗi trạm có view gộp sẵn (`sql/site_views.sql`), trung tâm chỉ hợp kết quả: **gộp hai giai đoạn** (giáo trình Mã 3.2). Lý do ở A.3.

### A.2. N2 — Số trạm mỗi truy vấn chạm, điều kiện nào được đẩy xuống

Đọc từ `EXPLAIN (ANALYZE, VERBOSE)` (`results/explain/q*_delay0.txt`):

| Truy vấn | Trạm chạm | Foreign Scan | Điều kiện/phép tính đẩy xuống trạm xa (Remote SQL) | Dòng trạm xa trả (hcm / cantho / dongnai) | Kết quả |
|---|---|---|---|---|---|
| Q1 | 1 | không có | — | — | 1.464 lượt |
| Q2 | 4 | 3 Async | cả JOIN + SUM … GROUP BY (qua view `drug_cost_by_year`) và `year = 2025` | 1 / 1 / 1 | 4 tỉnh, tổng 439.398.334.000 đ |
| Q3 | 4 | 3 Async | khoảng ngày 3/2026 **và** `hospital_id = ANY($1)` (danh sách bệnh viện Tây Ninh) | 43 / 17 / 17 | 1.436 lượt |
| Q4 | 4 | 3 Async | chỉ `specialty = 'cardio'`; **điều kiện jsonb không đẩy được** | 12.787 / 6.814 / 4.210 (giữ lại 3.382 / 1.769 / 1.129) | 7.516 bệnh nhân |
| Q5 | 4 | 3 Async | cả JOIN + `max(...)` GROUP BY (view `cardio_patient_bp`) và `max_bp_systolic >= 140` | 2.736 / 1.424 / 884 | 7.516 bệnh nhân |

**Q1 — 1 trạm, không có Foreign Scan** (ràng buộc 3 của đề). `visit` chia dẫn xuất theo `patient`, nên mọi lượt khám của bệnh nhân Tây Ninh (kể cả 105 lượt khám ở bệnh viện tỉnh khác) nằm ở trạm `tayninh`. Kế hoạch chỉ gồm `Seq Scan` hai bảng cục bộ, `Hash Join`, `HashAggregate`. Kết quả: cardio 658, eye 527, blood 279.

**Q2 — 4 trạm, mỗi trạm xa trả 1 dòng.** Chạm 4 trạm vì gộp theo cả 4 tỉnh cư trú, không phải vì liên vùng. Đúng đắn: bệnh nhân rời nhau giữa các trạm và đơn thuốc đi theo bệnh nhân, nên mỗi đơn chỉ được tính ở đúng 1 trạm; `drug` được sao chép nên giá có ngay tại trạm.

**Q3 — 4 trạm vì liên vùng.** Q3 hỏi theo **bệnh viện**, còn `visit` lưu theo tỉnh **cư trú** của bệnh nhân → 77 lượt khám ở bệnh viện Tây Ninh của bệnh nhân tỉnh khác nằm ở trạm của tỉnh họ. Danh sách 10 bệnh viện Tây Ninh lấy từ bản sao `hospital` cục bộ (InitPlan) rồi gửi sang trạm xa thành tham số mảng → cả điều kiện ngày và semijoin đều được đẩy xuống (giáo trình Mã 3.3). Tổng: 1.359 cục bộ + 43 + 17 + 17 = 1.436.

**Q4 — điều kiện jsonb lọc ở trung tâm.** Remote SQL chỉ có `specialty = 'cardio'`; điều kiện `(result->>'bp_systolic')::int >= 140` nằm ở dòng `Filter:` ngay dưới Foreign Scan (`Rows Removed by Filter: 9405 / 5045 / 3081`). Phép ép kiểu `text → int` không nằm trong các biểu thức postgres_fdw dịch được sang Remote SQL (§3.5: chỉ đẩy biểu thức an toàn). Hệ quả: trạm xa gửi về **23.811 dòng kèm cột jsonb**, trung tâm bỏ 17.531 dòng.

> Ghi chú số liệu: cột `foreign_rows` của Q4 trong `results.csv` (6.280) là số dòng **sau** bộ lọc tại trung tâm, không phải số dòng đi qua mạng (23.811). Các truy vấn khác không có Filter cục bộ nên hai số trùng nhau.

**Q5 — gộp hai giai đoạn trên bản quan hệ.** `max ≥ 140` ⇔ có ít nhất một lượt ≥ 140; mỗi bệnh nhân chỉ ở một trạm nên hợp 4 nhánh không trùng. Q4 = Q5 = 7.516 (D5). So với Q4: chỉ 5.044 dòng `patient_id` qua mạng thay vì 23.811 dòng jsonb.

### A.3. Vì sao phải thêm view gộp ở mỗi trạm (Q2, Q5)

Đo thủ công 2026-11-17 (trung vị thô, `NOTES.md` mục T6):

| Cách viết Q2 | Trễ 0 ms | Trễ 30 ms | Remote SQL |
|---|---|---|---|
| 4 nhánh JOIN viết ở trung tâm, cấu hình mặc định | 930 ms | 2.900 ms | kéo `prescription`, `visit` 2025, `patient` về rồi nối ở trung tâm |
| + `use_remote_estimate` cho cả server | 570–750 ms | 3.900 ms | đẩy được SUM … GROUP BY, nhưng **lập kế hoạch 1–2,8 s** |
| + `use_remote_estimate` chỉ cho bảng lớn | 225 ms | 2.330 ms | như trên, lập kế hoạch vẫn đắt khi có trễ |
| **View gộp sẵn ở mỗi trạm (đang dùng; `make bench`)** | **78 ms** | **468 ms** | chỉ đọc view, 1 dòng/trạm |

- Không có `use_remote_estimate`, postgres_fdw không biết kích thước bảng xa nên planner không chọn đẩy JOIN + GROUP BY xuống.
- Có `use_remote_estimate` thì planner gửi `EXPLAIN` sang trạm xa **ngay lúc lập kế hoạch**, mỗi lần 1 vòng khứ hồi → khi trễ 30 ms còn chậm hơn cả không đẩy.
- View gộp sẵn: không phụ thuộc mô hình chi phí, lập kế hoạch ~0,3 ms; đề cho phép thêm khung nhìn (không thêm bảng/cột). Q2: **930 → 78 ms**, **2.900 → 468 ms**.
- Q2 với view, trễ 0 ms: 40 ms trong 52 ms thực thi là nhánh cục bộ `tayninh` (nối 67.213 dòng đơn thuốc) → lúc này điểm nghẽn là tính toán tại chỗ, không phải mạng.

(Ước tính, **chưa đo**: viết Q2 thẳng trên `all_*` với `fetch_size` mặc định 100 thì riêng trạm hcm cần ~980 lần FETCH, trễ 30 ms ≈ 34 s.)

### A.4. N3 — Thời gian Q1–Q3 không trễ và trễ 30 ms

Cách đo: `make bench`, mỗi truy vấn 5 lần, bỏ lần đầu (lần đầu tốn thêm việc mở kết nối tới trạm xa, ví dụ Q2 lần 1: 200 ms, các lần sau 76–83 ms), lấy trung vị. Trễ 30 ms bằng `tc netem` trong container `tayninh`, chỉ áp cho gói đi tới cổng của trạm xa (5434–5436).

| Truy vấn | Trạm xa chạm | Trễ 0 ms | Trễ 30 ms | Tăng thêm | ≈ số vòng × 30 ms |
|---|---|---|---|---|---|
| Q1 | 0 | 2,7 ms | 2,6 ms | ≈ 0 | 0 |
| Q2 | 3 | 78 ms | 468 ms | +390 ms | ≈ 13 |
| Q3 | 3 | 65 ms | 457 ms | +392 ms | ≈ 13 |
| (Q4) | 3 | 388 ms | 706 ms | +318 ms | — |
| (Q5) | 3 | 85 ms | 455 ms | +370 ms | ≈ 12 |

LAN lab là Wi-Fi, RTT nền ~5 ms (ping máy A → B 5,17 ms, → C 5,81 ms), nên cột "0 ms" thực chất là "chỉ có trễ nền".

**1. Q1 không đổi** (chênh lệch 0,1 ms là nhiễu đo): không chạm trạm xa. Đây là lợi ích trực tiếp của việc chia `visit` theo `patient`.

**2. Số vòng khứ hồi, không phải số dòng, quyết định thời gian khi có trễ.** Q2 (3 dòng qua mạng) và Q3 (77 dòng) tăng gần như bằng nhau (~390 ms ≈ 13 × 30 ms). Mỗi lần hỏi một trạm xa, postgres_fdw cần một chuỗi lệnh, mỗi lệnh 1 vòng: mở giao dịch, DECLARE CURSOR, FETCH, CLOSE, COMMIT (giáo trình §1.4.2, Bảng 1.2).

**3. Vì sao tăng theo số trạm xa.** Nếu cả 5 bước trên chạy song song cho 3 trạm thì chỉ tăng ~5 × 30 = 150 ms; đo được ~390 ms. Vậy `async_capable` chỉ làm **bước lấy dữ liệu** chạy song song, còn các bước mở/đóng giao dịch và cursor đi **lần lượt từng trạm**. Mô hình gần đúng: tăng thêm ≈ (≈4 × số trạm xa + 1) × 30 ms → với 3 trạm xa: 13 × 30 = 390 ms, khớp số đo. Dấu hiệu trong EXPLAIN 30 ms của Q3:
- mỗi nút Foreign Scan chỉ tốn ~30–38 ms (1 vòng lấy dữ liệu);
- dòng đầu tiên của Append về ở mốc 104 ms (đã qua ~3 vòng mở giao dịch/cursor);
- `Execution Time` 338 ms, còn thời gian đo phía client 457 ms: phần chênh ~120 ms ≈ 3–4 vòng COMMIT ở 3 trạm, xảy ra sau khi thực thi xong.

(Đây là suy luận từ số đo, nhóm chưa đếm trực tiếp từng lệnh gửi đi. Hướng cải tiến chưa đo: tuỳ chọn `parallel_commit` của postgres_fdw cho COMMIT ở các trạm chạy song song.)

**4. Trạm cùng máy so với trạm ở máy B.** `dongnai` đặt cùng máy A với trạm trung tâm; `hcm` ở máy B, `cantho` ở máy C. Thời gian nút Foreign Scan khi không bật trễ:

| | dongnai (cùng máy A) | hcm (máy B) | cantho (máy C) |
|---|---|---|---|
| Q2 | 0,8 ms | 4,2 ms | 6,4 ms |
| Q3 | 0,6 ms | 8,7 ms | 8,4 ms |
| (Q5) | 0,7 ms | 11,2 ms | 11,4 ms |

Cùng máy thì một vòng khứ hồi gần như không tốn gì; qua Wi-Fi mỗi vòng tốn ~5 ms nền. Lưu ý: khi `delay-on`, netem lọc theo cổng nên `dongnai` (cổng 5436) cũng bị cộng 30 ms (EXPLAIN 30 ms: dongnai ~31 ms, hcm ~38 ms) → phép so sánh cùng máy/khác máy chỉ có ý nghĩa ở mức trễ 0 ms.

**5. Q4** (ngoài phạm vi N3, đưa vào để giải thích): chậm nhất khi không trễ (388 ms), phần lớn do riêng nhánh hcm (dòng đầu về ở mốc 260 ms, trong khi cantho chỉ 18 ms). Có khả năng do hcm phải chuyển 12.787 dòng jsonb, vượt `fetch_size` nên cần 2 lần FETCH, cộng dao động Wi-Fi; **chưa đủ số liệu để khẳng định**, cần đo lại. Q5 nhanh hơn Q4 ~4,5 lần khi không trễ (85 so với 388 ms), ~1,5 lần khi trễ 30 ms (455 so với 706 ms) — khi có trễ, số vòng khứ hồi lấn át khối lượng dữ liệu.

---

## B. Dàn ý slide (đề: 4 phút cho N1–N5 → TV2 ~1,5 phút, 3 slide)

1. **N2 — Trạm chạm và điều kiện đẩy xuống**: bảng A.2 rút gọn (Q1 1 trạm, không Foreign Scan; Q3 đẩy `hospital_id = ANY`, trạm xa trả 43/17/17). Ảnh chụp 3 dòng Remote SQL của Q3.
2. **Gộp hai giai đoạn**: Q2 930 → 78 ms; vì sao không dùng `use_remote_estimate` (lập kế hoạch 1–2,8 s khi trễ).
3. **N3 — Trễ 30 ms**: biểu đồ cột Q1–Q3 0/30 ms. Thông điệp: tăng ≈ số vòng khứ hồi × 30 ms, các bước mở/đóng đi lần lượt từng trạm nên tăng theo số trạm xa; trạm cùng máy 0,6 ms so với qua Wi-Fi 8,7 ms.

---

## C. Kịch bản demo D3–D6 (chạy trên máy A, sau `make all`)

Đề yêu cầu: D3 Q1, Q2 đúng như đối chứng, Q1 không có Foreign Scan · D4 Q3 đúng, giải thích chạm trạm nào, vì sao · D5 Q4, Q5 cùng kết quả · D6 bật/tắt trễ, chạy lại Q1–Q3: Q1 gần như không đổi, Q2, Q3 tăng, giải thích mức tăng.

Lệnh tiện dùng (dán vào terminal trong thư mục repo):

```bash
q()  { { echo '\timing on'; cat sql/queries/$1.sql; } | docker exec -i final_tayninh psql -U postgres hospital; }
r()  { docker exec -i final_ref psql -U postgres hospital < sql/queries_ref/$1.sql; }
ex() { { echo 'EXPLAIN (VERBOSE)'; cat sql/queries/$1.sql; } | docker exec -i final_tayninh psql -U postgres hospital; }
# D6: chạy Q1–Q3 hai lượt trong CÙNG một phiên psql; lượt 1 tốn thêm việc mở kết nối tới trạm xa, chỉ đọc lượt 2
d6() { { echo '\timing on'; for i in 1 2; do cat sql/queries/q1.sql sql/queries/q2.sql sql/queries/q3.sql; done; } | docker exec -i final_tayninh psql -U postgres hospital | grep '^Time:'; }
```

| Demo | Làm | Nói |
|---|---|---|
| **D3** | `q q1; r q1; ex q1 \| grep -c "Foreign Scan"` → `q q2; r q2` | Q1 1.464 lượt khớp ref; đếm "Foreign Scan" = 0. Q2 4 dòng khớp ref; mỗi trạm tự tính tổng, trả 1 dòng. |
| **D4** | `q q3 \| tail -3; ex q3 \| grep -A2 "Foreign Scan"` | 1.436 dòng; chạm 4 trạm vì 77 lượt của bệnh nhân tỉnh khác nằm ở trạm tỉnh họ; Remote SQL có `hospital_id = ANY(...)` → trạm xa chỉ trả 43/17/17 dòng. |
| **D5** | `q q4 \| tail -3; q q5 \| tail -3` | Cùng 7.516. Q4 đọc jsonb, Q5 đọc `visit_cardio`; khớp nhau nhờ ghi cùng giao dịch + CHECK đủ key. |
| **D6** | `d6` (trễ 0) → `make delay-on` → `d6` → `make delay-off` | Đọc các dòng `Time:` của **lượt thứ hai**. Q1 vẫn ~3 ms; Q2, Q3 lên ~450 ms ≈ 13 vòng × 30 ms. **Luôn chạy `make delay-off`** sau demo. |

Mỗi lần gọi `q`/`d6` là một phiên psql mới, nên lần chạy đầu trong phiên phải mở lại kết nối tới trạm xa (khi trễ 30 ms, phần này tốn thêm đáng kể) — vì vậy D6 dùng `d6` và chỉ đọc lượt 2. `\timing` là 1 lần chạy, số có thể lệch so với trung vị trong `results.csv`; nói rõ khi demo. Dự phòng: mở sẵn `results/explain/q1_delay0.txt`, `q3_delay0.txt`, `results/results.csv`.

---

## D. Câu hỏi vấn đáp (phần TV2)

**Vì sao Q1 không có Foreign Scan?**
`visit` chia dẫn xuất theo `patient`. Q1 lọc bệnh nhân Tây Ninh → mọi dữ liệu ở trạm `tayninh`, truy vấn viết trên bảng cục bộ, không qua `all_*`. Nếu chia `visit` theo bệnh viện thì 105 lượt (hcm 41, cantho 36, dongnai 28) ở trạm khác → buộc có Foreign Scan.

**Q3 chạm những trạm nào, vì sao?**
Cả 4. Q3 hỏi theo bệnh viện Tây Ninh, nhưng lượt khám lưu ở trạm tỉnh cư trú của bệnh nhân: 1.359 lượt ở tayninh, 43/17/17 lượt của bệnh nhân hcm/cantho/dongnai. Đây là đánh đổi để Q1, Q2, Q4, Q5 chạy tốt.

**Vì sao không bật `use_remote_estimate`?**
Planner phải gửi EXPLAIN sang trạm xa lúc lập kế hoạch → thêm vòng khứ hồi; đo được lập kế hoạch 1–2,8 s khi trễ 30 ms, Q2 3.900 ms (chậm hơn cả mặc định 2.900 ms). View gộp sẵn cho 468 ms.

**Vì sao trễ 30 ms mà Q2 tăng ~390 ms?**
Mỗi trạm xa cần chuỗi lệnh mở giao dịch, DECLARE, FETCH, CLOSE, COMMIT. Async chỉ làm FETCH song song; các bước kia đi lần lượt 3 trạm → ~13 vòng × 30 ms. Vì vậy thời gian tăng theo số trạm xa.

**Vì sao Q2 và Q3 tăng như nhau dù số dòng khác nhau?**
Cả hai đều vừa 1 lần FETCH mỗi trạm (`fetch_size` 10.000), nên số vòng bằng nhau. Khi có trễ, số vòng quyết định, không phải số dòng.

**`fetch_size` và `async_capable` để làm gì?**
`fetch_size 10000`: mỗi lần FETCH lấy tối đa 10.000 dòng thay vì 100 → ít vòng. `async_capable`: các nhánh Foreign Scan trong Append lấy dữ liệu song song.

**Vì sao Q2 cộng 4 dòng là đúng?**
Bệnh nhân rời nhau giữa các trạm (`make check` kiểm), đơn thuốc dẫn xuất qua visit → patient, nên mỗi đơn chỉ tính ở 1 trạm.

**Vì sao điều kiện jsonb của Q4 không đẩy xuống? Sửa thế nào?**
Phép ép kiểu `text → int` không thuộc các biểu thức postgres_fdw đẩy được, nên chỉ `specialty = 'cardio'` được gửi đi. Hướng sửa (chưa đo, phải kiểm lại kết quả vẫn 7.516): dùng toán tử jsonb thuần như `result @? '$.bp_systolic ? (@ >= 140)'`, hoặc làm view lọc sẵn ở mỗi trạm như Q5.

**Trạm cùng máy khác gì trạm ở máy B?**
Khi không trễ: Foreign Scan dongnai 0,6 ms, hcm 8,7 ms (Q3) — khác nhau ở trễ nền Wi-Fi ~5 ms/vòng. Khi bật delay-on cả hai đều +30 ms vì netem lọc theo cổng.

**Một trạm chết thì truy vấn nào còn chạy?**
Q1 chạy (chỉ dùng trạm tayninh). Q2–Q5 lỗi "could not connect to server hcm" (D8).

**Vì sao lấy trung vị, bỏ lần đầu?**
Lần đầu tốn thêm việc mở kết nối tới trạm xa (Q2 lần 1: 200 ms, các lần sau 76–83 ms). Trung vị ít bị một lần đo lệch do Wi-Fi ảnh hưởng.

---

## Đo thêm trên máy A (ai chạy cũng được, trước 20/12)

Ba việc dưới đây giúp các nhận định ở A.3, A.4 có số liệu gốc. Chạy trên máy A, sau `make all` (theo phân công, mỗi người đều tự chạy `make all` ít nhất một lần). Mở psql ở trạm trung tâm:

```bash
docker exec -it final_tayninh psql -U postgres hospital
```

Trong psql gõ `\timing on`, mỗi câu chạy 5 lần, bỏ lần đầu, ghi trung vị. Làm một lần với trễ 0 ms, một lần sau `make delay-on` (nhớ `make delay-off` khi xong). Lưu bảng số vào `results/n3_extra.csv` để TV2 soát và đưa vào báo cáo.

**1. Q2 viết 4 nhánh JOIN (không dùng view)** — số "930 ms / 2.900 ms" ở A.3:

```sql
SELECT p.home_province, sum(pr.quantity * d.price) FROM public.prescription pr JOIN public.visit v USING (visit_id) JOIN public.patient p USING (patient_id) JOIN public.drug d USING (drug_code) WHERE v.visit_date >= '2025-01-01' AND v.visit_date < '2026-01-01' GROUP BY 1
UNION ALL
SELECT p.home_province, sum(pr.quantity * d.price) FROM hcm.prescription pr JOIN hcm.visit v USING (visit_id) JOIN hcm.patient p USING (patient_id) JOIN hcm.drug d USING (drug_code) WHERE v.visit_date >= '2025-01-01' AND v.visit_date < '2026-01-01' GROUP BY 1
UNION ALL
SELECT p.home_province, sum(pr.quantity * d.price) FROM cantho.prescription pr JOIN cantho.visit v USING (visit_id) JOIN cantho.patient p USING (patient_id) JOIN cantho.drug d USING (drug_code) WHERE v.visit_date >= '2025-01-01' AND v.visit_date < '2026-01-01' GROUP BY 1
UNION ALL
SELECT p.home_province, sum(pr.quantity * d.price) FROM dongnai.prescription pr JOIN dongnai.visit v USING (visit_id) JOIN dongnai.patient p USING (patient_id) JOIN dongnai.drug d USING (drug_code) WHERE v.visit_date >= '2025-01-01' AND v.visit_date < '2026-01-01' GROUP BY 1;
```

**2. Câu trên khi bật `use_remote_estimate`** — số "570–750 ms / 3.900 ms" ở A.3. Bật, đo lại câu 1, rồi **tắt ngay** (nếu quên, `make link` cũng xoá):

```sql
ALTER SERVER hcm OPTIONS (ADD use_remote_estimate 'true');
ALTER SERVER cantho OPTIONS (ADD use_remote_estimate 'true');
ALTER SERVER dongnai OPTIONS (ADD use_remote_estimate 'true');
-- ... đo câu 1 ...
ALTER SERVER hcm OPTIONS (DROP use_remote_estimate);
ALTER SERVER cantho OPTIONS (DROP use_remote_estimate);
ALTER SERVER dongnai OPTIONS (DROP use_remote_estimate);
```

**3. Q3 với 1, 2, 3 trạm xa** — xác nhận "tăng theo số trạm xa" ở A.4 ý 3. Đo cả trễ 0 ms và 30 ms rồi lấy hiệu (phần tăng thêm). Câu dưới là 1 trạm xa; thêm nhánh `cantho.visit` rồi `dongnai.visit` (cùng điều kiện) để có 2 và 3 trạm xa:

```sql
SELECT * FROM public.visit WHERE visit_date >= '2026-03-01' AND visit_date < '2026-04-01' AND hospital_id = ANY(ARRAY(SELECT hospital_id FROM public.hospital WHERE province = 'tayninh'))
UNION ALL
SELECT * FROM hcm.visit WHERE visit_date >= '2026-03-01' AND visit_date < '2026-04-01' AND hospital_id = ANY(ARRAY(SELECT hospital_id FROM public.hospital WHERE province = 'tayninh'));
```

Dự đoán phần tăng thêm theo mô hình ở A.4: mỗi trạm xa thêm khoảng 4 vòng × 30 ≈ 120 ms (1 trạm ~+150 ms, 2 trạm ~+270 ms, 3 trạm ~+390 ms). Nếu số đo lệch nhiều thì TV2 sửa lại ý 3.
