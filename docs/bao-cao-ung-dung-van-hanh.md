# TV3 — Ứng dụng & vận hành (bản nháp)

> **Bản nháp cũ (3 máy, số đo 2026-11-17).** Hệ nay chạy trên 2 máy và đã đo lại ngày 24–25/12/2026. Số liệu và cách giải thích chính thức nằm ở [`bao-cao/bao-cao.pdf`](bao-cao/bao-cao.pdf); riêng N3: mỗi vòng tăng 35 ms, 13 vòng ≈ 455 ms, không còn là 390 ms.

Gồm 4 phần (cùng khuôn với bản nháp TV2):
- **A. Nội dung đưa vào báo cáo PDF** (~3 trang): triển khai & tự động hoá (`make all`, Docker, `tc netem`), giao diện nhập liệu, dashboard theo dõi, giải thích **N4** và **N5** theo đúng Mục 4–6 của đề.
- **B. Dàn ý slide phần TV3 & khung ghép slide chung** · **C. Kịch bản demo D7–D8** · **D. Câu hỏi vấn đáp phần TV3** — **chỉ để chuẩn bị trình bày/bảo vệ, không đưa vào PDF**.

Nguồn số liệu:
- `results/n4_crossregion.csv`, `results/n5_storage.csv`, `results/n5_gin.csv`: đo bằng `make bench` trên 3 máy lab, 2026-11-17 (trùng bộ số liệu với TV1, TV2).
- Ma trận 4×4 lượt khám liên vùng và số lượng dòng từng bảng: `results/n1_fragments.csv`, `docs/design.html`, `NOTES.md`.
- Các con số dự đoán khi tỉ lệ liên vùng tăng lên 30% ở A.4 là **ước tính tính toán theo phân phối của `generate.py`** (không sửa bộ sinh), được ghi rõ.

> Lưu ý trước khi xuất PDF nộp chính thức: khi demo trên đúng 3 laptop (Mac + 2 Windows WSL2 qua hotspot), cần chạy lại `make bench` trên 3 laptop đó để cập nhật các con số thời gian (đặc biệt `n5_gin.csv` và `results.csv`) nếu có thay đổi, đồng thời chụp 2 ảnh màn hình thật của Giao diện nhập liệu (`:8080`) và Dashboard (`:8090`) chèn vào vị trí đã đánh dấu ở A.2, A.3.

---

## A. Báo cáo — Mục "Ứng dụng, vận hành và phân tích N4, N5"

### A.1. Triển khai đa máy, Docker, `tc netem` và tự động hoá (`make all`)

Hệ thống triển khai trên 3 máy tính trong cùng mạng LAN theo mô hình **Phụ lục B Tập 2 / `cs5104_labs/lan`** (không dùng SSH; mỗi máy tự bật các container trạm của mình, máy A nối tới các trạm bằng địa chỉ IP qua cổng PostgreSQL):

```text
  [Máy A — 192.168.80.201]                      [Máy B — 192.168.80.202]
  ├─ final_tayninh (:5433, trung tâm, FDW) ──LAN──► final_hcm    (:5434)
  ├─ final_dongnai (:5436, trạm cùng máy)    │
  ├─ final_ref     (:5437, CSDL đối chứng)   │  [Máy C — 192.168.80.203]
  ├─ Entry UI      (:8080, ghi thẳng trạm)   └─LAN► final_cantho (:5435)
  └─ Dashboard     (:8090, đọc thẳng 5 DB)
```

*(Chú thích triển khai: địa chỉ IP mặc định trên là của 3 máy phòng lab; khi chuyển sang 3 laptop bảo vệ, chỉ cần chạy `make ip` trên từng máy và sửa đúng 3 dòng `ip` trong `[machines.A/B/C]` của `deploy.toml`.)*

Các thành phần hạ tầng và vận hành chính:
- **Cấu hình tập trung (`deploy.toml` + `scripts/deployment.py`):** địa chỉ IP chỉ khai báo một lần ở `[machines.A/B/C]`; từng trạm và `ref` ánh xạ qua trường `machine`, kèm `port` và `site_no` (1–4). `deployment.py` xác thực đủ 4 trạm, `tayninh` là trung tâm, không trùng `(ip, port)`, và cung cấp lệnh `make wait` gọi `pg_isready` qua IP tới cả 5 container (tối đa 120 s), in rõ gợi ý `make up MACHINE=X` và mở tường lửa nếu trạm nào chưa sẵn sàng.
- **Đóng gói container (`docker/Dockerfile`, `docker-compose.yml`):** dựng image `cs5104/postgres-netem:18` từ `postgres:18` cài thêm `iproute2`, cấp quyền `NET_ADMIN`, bật `listen_addresses=*`, gắn named volume riêng cho từng trạm và healthcheck `pg_isready` (2 s). Dùng Compose profile `A`, `B`, `C` nên trên máy B và C chỉ cần Docker, `make` và `git` — không cần Python hay `psql`.
- **Không phụ thuộc `psql` cài trên host (`scripts/psql.sh`):** mọi bước nạp và liên kết chạy `psql` bên trong container `final_tayninh` (`docker exec -i`), truyền CSV/SQL qua `STDIN`/`STDOUT`. Toàn bộ script shell tuân thủ cú pháp Bash 3.2 (không dùng `declare -A`, `mapfile`) để chạy đồng nhất trên cả macOS và Ubuntu/WSL2.
- **Giả lập trễ chọn lọc (`scripts/delay.sh`):** chạy `tc` trên giao diện `eth0` trong container `final_tayninh` với hàng đợi `prio` (3 band) + `netem delay 30ms` ở band `1:3`, và gắn bộ lọc `u32` khớp đúng TCP `dport` của 3 trạm xa đọc động từ `deploy.toml` (`5434`, `5435`, `5436`). Nhờ vậy chỉ các gói từ trung tâm sang trạm xa chịu trễ +30 ms mỗi vòng khứ hồi; kết nối từ client tới `tayninh` hay `ref` không bị ảnh hưởng.
- **Tự động hoá bằng `Makefile` + `mk/*.mk`:** máy A chạy `make setup` một lần (tạo `.venv` Python ≥ 3.11 cài `psycopg[binary]`). Sau khi máy B, C chạy `make up MACHINE=B|C`, máy A chạy một lệnh duy nhất `make all` (`up MACHINE=A → wait → data → load → link → check → bench`) hoàn tất từ máy sạch không cần thao tác tay (~52 s trên 3 máy lab, 124 PASS, 0 FAIL). Tóm tắt các lệnh `make`:

| Nhóm lệnh | Chạy ở | Chức năng |
|---|---|---|
| `up MACHINE=A\|B\|C` / `down MACHINE=...` | Máy tương ứng | Bật trạm của máy / dừng và xoá container **cùng volume dữ liệu** |
| `setup`, `ip`, `wait` | A / mọi máy / A | Tạo `.venv` + `psycopg`; in IP LAN; chờ 5 DB sẵn sàng qua IP |
| `data`, `load`, `link`, `check`, `bench` | A | Sinh CSV (`generate.py`), nạp `ref` & 4 trạm, tạo FDW + `all_*`, kiểm tra 124 mục, đo hiệu năng |
| `delay-on` / `delay-off` | A | Bật/tắt trễ 30 ms bằng `tc netem` tới các cổng trạm xa |
| `entry`, `dash` | A | Khởi động giao diện nhập liệu (`:8080`) và dashboard (`:8090`) |
| `site-down SITE=x` / `site-up SITE=x` | Máy chứa trạm `x` | Dừng/bật container `final_<x>` (chờ `healthy` ≤ 60 s) phục vụ D8 |
| `watch-sql SITE=x` / `watch-sql-off SITE=x` | Máy chứa trạm `x` | Xem live câu SQL đến trạm `x` (kèm IP máy gọi, ẩn nhịp poll dashboard; `Ctrl+C` tự tắt log) |
| `all` | A | Dựng trọn chu trình từ máy sạch sau khi B, C đã chạy `make up` |

- **Phương án dự phòng mạng cho buổi bảo vệ:** vì Wi-Fi trường thường chặn giao tiếp ngang hàng giữa máy khách, 3 laptop kết nối qua **điểm phát Wi-Fi của điện thoại** (tắt VPN, mở tường lửa cổng `5434` trên máy B, `5435` trên máy C, và `5433/5436/5437/8080/8090` trên máy A). Image Docker được build sẵn trước buổi bảo vệ để không phụ thuộc Internet.

---

### A.2. Giao diện nhập liệu (`scripts/entry.py`, máy A, cổng 8080)

Giao diện web viết bằng thư viện chuẩn Python (`ThreadingHTTPServer`) và `psycopg`, đáp ứng đầy đủ yêu cầu Mục 4 và demo D7, D8:

1. **Định tuyến trực tiếp vào đúng trạm cư trú:** người dùng chọn tỉnh cư trú của bệnh nhân (`tayninh`, `hcm`, `cantho`, `dongnai`). Máy chủ tra địa chỉ `IP:cổng` của trạm đích từ `deploy.toml` và mở kết nối trực tiếp tới trạm đó (**không đi qua `postgres_fdw`**). Danh mục 30 bệnh viện và 500 thuốc của biểu mẫu được tải từ bản sao cục bộ của chính trạm đích (`GET /catalog?site=<trạm>`), cho phép chọn bệnh viện thuộc bất kỳ tỉnh nào để nhập **lượt khám liên vùng**.
2. **Biểu mẫu động theo chuyên khoa và kiểm tra đầu vào chặt:** chọn `cardio`, `eye` hay `blood` sẽ hiển thị đúng nhóm trường tương ứng (cardio: huyết áp, nhịp tim, nhịp/QT điện tim; eye: thị lực hai mắt, nhãn áp, 1–3 chẩn đoán; blood: bạch cầu, hồng cầu, đường huyết, 1–4 xét nghiệm tự điền đơn vị). Phía máy chủ kiểm tra lại toàn bộ kiểu dữ liệu, khoảng giá trị, số chữ số thập phân, chặn `NaN`/`Infinity`, giới hạn kích thước JSON ≤ 64 KB, escape HTML và kiểm tra `X-CSRF-Token`.
3. **Nhất quán `jsonb` và bản quan hệ trong một giao dịch duy nhất:** hàm `run_site` mở một khối `with connection:` trên trạm đích. Trong cùng giao dịch đó:
   - Nếu là bệnh nhân mới: `INSERT INTO patient` dùng `nextval('patient_id_seq')` với `home_province = <trạm>`. Nếu là bệnh nhân có sẵn: dùng trực tiếp `patient_id` (nếu không tồn tại tại trạm đích, FK cục bộ sẽ từ chối — giao diện không dò trạm khác).
   - `INSERT INTO visit` dùng `nextval('visit_id_seq')`, lưu cột `result` dạng `Jsonb(result)`.
   - Hàm `relational_rows()` chiếu **cùng đối tượng `result`** đó thành các dòng quan hệ (`visit_cardio`, hoặc `visit_eye` + `visit_eye_diagnosis` với `seq` bắt đầu từ 1, hoặc `visit_blood` + `visit_blood_test`) và chèn ngay trong cùng giao dịch.
   - Ghi 0–3 dòng đơn thuốc vào `prescription` bằng `nextval('prescription_id_seq')`.
   - Nếu bất kỳ bước nào gặp lỗi (ràng buộc `CHECK`, `FK`, hay mất mạng), toàn bộ giao dịch được **rollback**, không bao giờ để lại tình trạng lệch giữa `visit.result` và 5 bảng quan hệ.
4. **Phản hồi rõ ràng và không chuyển trạm khi trạm đích chết:**
   - Khi thành công: hiển thị rõ tên trạm, máy (`A/B/C`), `IP:cổng`, các mã vừa sinh (`patient_id`, `visit_id`, `prescription_ids`), đánh dấu **`Liên vùng: Có/Không`** kèm tỉnh bệnh viện và thời gian thực thi.
   - Khi trạm đích mất kết nối (`connect_timeout = 3 s`): báo đỏ tên trạm, máy, `IP:cổng` cùng thông báo *"Không kết nối được trạm đích. Không có dữ liệu nào được ghi. Không chuyển sang trạm khác."* Nếu đứt kết nối đúng pha `COMMIT` (không có `sqlstate`), hệ thống cảnh báo trạng thái chưa xác nhận để người dùng kiểm tra trước khi nhập lại nhằm tránh ghi trùng.
5. **Chức năng "Thêm ngẫu nhiên N dòng" (`POST /random`):** nhận `N` từ 1 đến 10.000 (mặc định 100, seed `731905`) cho 1 trạm cụ thể hoặc **cả 4 trạm** (chia vòng tròn đều, chênh tối đa 1 lượt giữa các trạm). Mỗi lượt khám gán cho bệnh nhân có sẵn của trạm, giữ nguyên phân phối của bộ sinh (chuyên khoa 45/35/20, tỉ lệ liên vùng 7%, ngày trong `2025-01-01` đến `2026-06-30`, 0–3 đơn thuốc). Mỗi trạm chạy trong một giao dịch độc lập nên nếu một trạm lỗi thì kết quả của các trạm còn lại vẫn rõ ràng, tách bạch.

*(Vị trí chèn ảnh trong báo cáo PDF: Hình X.1 — Ảnh chụp giao diện nhập liệu `http://<IP-A>:8080` khi thêm thành công một lượt khám liên vùng vào trạm `hcm`.)*

---

### A.3. Dashboard theo dõi (`scripts/dashboard.py`, máy A, cổng 8090)

Dashboard theo dõi toàn bộ 4 trạm và CSDL đối chứng `ref` theo thiết kế chỉ đọc, tách biệt hoàn toàn với `postgres_fdw`:

1. **Đọc thẳng từng trạm, không qua `postgres_fdw`:** khởi chạy 5 luồng nền độc lập (`poll_site`), mỗi luồng giữ kết nối trực tiếp tới một DB (`tayninh`, `hcm`, `cantho`, `dongnai`, `ref`) theo `deploy.toml`. Mọi kết nối ép chế độ chỉ đọc (`default_transaction_read_only=on`), `statement_timeout=800 ms`, `connect_timeout=1 s` và TCP keepalive (`keepalives_idle/interval/count = 1`, `tcp_user_timeout = 1000 ms`) để phát hiện nhanh đứt mạng.
2. **Truy vấn gom 10 bảng trong một lượt đọc:** mỗi giây (`POLL_INTERVAL = 1,0 s`), mỗi luồng chạy một câu `UNION ALL` duy nhất lấy đồng thời tổng số dòng và số dòng mới của cả 10 bảng (`patient_id > 20000`, `visit_id > 80000`, `prescription_id > 200000`, các bảng con dùng `visit_id > 80000`), kèm thời gian phản hồi (ms).
3. **Đảm bảo độ tươi và tự làm mới ≤ 2 giây:** một luồng giám sát riêng (`watch_freshness`, chu kỳ 0,1 s) tự động chuyển trạng thái trạm sang đỏ (`down`) ngay khi quá **`STALE_AFTER = 2,0 s`** chưa có lần đọc thành công — kể cả khi socket TCP bị treo chưa kịp trả lỗi. Trình duyệt gọi `GET /api/state` mỗi 1 giây (timeout 900 ms); HTTP handler chỉ trả về bản sao snapshot trong bộ nhớ, **không bao giờ truy vấn trực tiếp DB** khi phục vụ trình duyệt. Khi một trạm mất kết nối, số đếm gần nhất được giữ lại với nhãn *"Số đếm cũ, chỉ để tham khảo"* nhưng **không bao giờ thay bằng 0 và không cộng vào tổng 4 trạm**.
4. **Thông tin hiển thị đầy đủ theo yêu cầu đề:**
   - **5 ô trạng thái:** mỗi ô hiển thị tên trạm, máy (`A/B/C`), `IP:cổng`, vai trò (trung tâm / phân mảnh / đối chứng), trạng thái xanh/đỏ/vàng, mốc kiểm tra, độ trễ truy vấn, thông báo lỗi (nếu có) và bảng số dòng + số dòng mới của cả 10 bảng (ô thay đổi nháy sáng để dễ quan sát lúc demo D7).
   - **Bảng đối chiếu 8 bảng phân mảnh với `ref`:** hiện `Tổng 4 trạm`, `Đối chứng`, `Chênh lệch` và `Dòng mới`. Quy ước màu: **xanh** khi chênh lệch = 0; **vàng** khi chênh lệch khớp đúng số dòng mới nhập tay (D7); **đỏ** khi chênh lệch bất thường; ẩn tổng (`—`) nếu thiếu bất kỳ trạm nào.
   - **Bảng đối chiếu 2 bảng sao chép (`hospital`, `drug`):** so từng trạm với `ref` (không cộng dồn bản sao).
   - **Nhật ký sự kiện:** giữ 200 sự kiện mới nhất theo thứ tự ngược thời gian (`Đã kết nối`, `Mất kết nối`, `Đã kết nối lại`, `<table>: +N dòng`), tự bảo toàn mốc đối chiếu qua thời gian trạm mất kết nối.

*(Vị trí chèn ảnh trong báo cáo PDF: Hình X.2 — Ảnh chụp dashboard `http://<IP-A>:8090` ở trạng thái đủ 5 ô xanh và trạng thái D8 khi trạm `hcm` đỏ kèm nhật ký "Mất kết nối".)*

---

### A.4. N4 — Tỉ lệ dòng liên vùng và dự đoán khi tăng lên 30%

#### Số liệu thực đo trên dữ liệu lab

Bộ sinh `generate.py` định nghĩa lượt khám liên vùng là `hospital.province <> patient.home_province` với xác suất `CROSS = 0,07`. Đo trực tiếp trên từng trạm bằng `scripts/bench.py` (`results/n4_crossregion.csv`):

| Trạm (tỉnh cư trú) | Tổng lượt khám (`visit`) | Lượt liên vùng | Tỉ lệ liên vùng | Khám tại BV Tây Ninh |
|---|---:|---:|---:|---:|
| `tayninh` | 26.907 | 1.974 | 7,34% | 24.933 (nội tỉnh) |
| `hcm` | 28.697 | 2.041 | 7,11% | **702** (liên vùng) |
| `cantho` | 14.936 | 1.049 | 7,02% | **356** (liên vùng) |
| `dongnai` | 9.460 | 660 | 6,98% | **257** (liên vùng) |
| **Tổng toàn hệ** | **80.000** | **5.724** | **7,16%** | **26.248** (1.315 ngoại tỉnh) |

Tổng cộng có **5.724 / 80.000 lượt khám (7,16%)** là liên vùng, thuộc 4.964 bệnh nhân. Tỉ lệ ở cả 4 trạm phân bố đều quanh tham số 7% của bộ sinh (từ 6,98% đến 7,34%).

#### Vì sao theo thiết kế các dòng này làm Q3 phải đi qua mạng

- Thiết kế chọn **hồ sơ đi theo bệnh nhân**: `visit` phân mảnh dẫn xuất theo `patient.home_province` để Q1 chạy trọn trên `tayninh` (0 Foreign Scan) và toàn bộ 9 khoá ngoại đều cục bộ.
- Ngược lại, **Q3** lọc theo **tỉnh của bệnh viện** (`hospital.province = 'tayninh'`, tháng 3/2026). Bệnh nhân cư trú ở `hcm`, `cantho`, `dongnai` đến khám tại bệnh viện Tây Ninh có hồ sơ nằm tại chính trạm cư trú của họ chứ không nằm ở `tayninh`.
- Trong toàn bộ 18 tháng dữ liệu, có **1.315 lượt** khám tại bệnh viện Tây Ninh nằm ở 3 trạm xa (`hcm` 702, `cantho` 356, `dongnai` 257). Riêng tháng 3/2026 (Q3), trong tổng số **1.436 lượt**, trạm `tayninh` giữ 1.359 lượt nội tỉnh và phải kéo về **77 lượt (5,36%)** từ 3 trạm xa (`hcm` 43, `cantho` 17, `dongnai` 17). Nhờ `hospital` được sao chép và Q3 dùng semijoin `hospital_id = ANY(...)`, điều kiện lọc được đẩy xuống từng trạm nên chỉ đúng 77 dòng đi qua mạng.
- Các truy vấn khác không bị liên vùng làm tăng số trạm chạm: **Q1** chỉ đọc `tayninh` (kể cả 105 lượt bệnh nhân Tây Ninh đi khám ở tỉnh khác trong 3/2026 vẫn nằm tại `tayninh`); **Q2, Q4, Q5** chạm 4 trạm vì phải gộp/đếm trên toàn bộ bệnh nhân 4 tỉnh chứ không vì liên vùng.

#### Dự đoán khi tỉ lệ liên vùng tăng từ 7% lên 30%

*(Các con số dưới đây là **ước tính theo mô hình bộ sinh** `generate.py`: tổng 80.000 lượt trong 546 ngày từ 2025-01-01 đến 2026-06-30, tháng 3/2026 chiếm `31/546 ≈ 5,68%`; khi liên vùng, bệnh nhân chọn đều 1 trong 3 tỉnh còn lại với xác suất `0,30 / 3 = 0,10` mỗi tỉnh.)*

| Chỉ số | Thực đo ở ~7% | Ước tính ở 30% | Hệ quả chính |
|---|---:|---:|---|
| Tổng lượt liên vùng toàn hệ | 5.724 (7,16%) | ~24.000 (30,0%) | Tăng ~4,2× số dòng có tỉnh BV ≠ tỉnh cư trú |
| Lượt ngoại tỉnh tại BV Tây Ninh (18 tháng) | 1.315 | ~5.309 (`hcm` ~2.870, `cantho` ~1.494, `dongnai` ~946) | Tăng ~4,0× |
| Q3 (3/2026): dòng từ 3 trạm xa | **77** (`43/17/17`, 5,36% Q3) | **~301–323** (`~163/85/54`, ~22–23% Q3) | Vẫn ≪ `fetch_size 10000` → vẫn **1 FETCH/trạm** |
| Q3 thời gian (trễ 30 ms, `fetch_size 10000`) | 457 ms | Gần như giữ nguyên (~460 ms) | Số vòng khứ hồi không đổi; chỉ tăng nhẹ vài ms truyền ~250 dòng |
| Q3 nếu dùng `fetch_size` mặc định 100 | 1 FETCH/trạm | `hcm` vượt 100 dòng → **2 FETCH** (+1 vòng ≈ +30 ms) | Lộ rõ vai trò của `fetch_size 10000` |
| Q1 (BN Tây Ninh, 3/2026) | 1 trạm, 0 Foreign Scan | **Vẫn 1 trạm, 0 Foreign Scan** | ~439 lượt khám ngoài tỉnh của BN Tây Ninh vẫn nằm tại `tayninh` |
| Q2, Q4, Q5 | 4 trạm (theo bệnh nhân) | **Không đổi** | Phân mảnh và gộp 2 giai đoạn vẫn theo `home_province` |
| Ghi dữ liệu từ quầy bệnh viện (D7/D8) | 7,16% lượt ghi qua mạng | **30% lượt ghi qua mạng** | Tăng ~4,2× lưu lượng ghi liên trạm và số ca bị chặn khi một trạm chết |

**Nhận xét:** với thiết kế hiện tại (đã có `fetch_size 10000`, `async_capable`, sao chép `hospital`), việc tỉ lệ liên vùng tăng lên 30% **không làm vỡ hiệu năng đọc của Q3** ở phạm vi một tháng vì số dòng trả về mỗi trạm vẫn lọt trong một lần `FETCH`, và càng làm nổi bật lợi thế của chia theo bệnh nhân đối với Q1 (nếu chia theo bệnh viện thì tới ~30% lượt của Q1 ≈ 439 lượt sẽ bị đẩy sang trạm xa). Tuy nhiên, **tác động vận hành lớn nhất nằm ở chiều ghi và tính sẵn sàng**: gần 1/3 lượt khám tại bệnh viện phải ghi qua mạng tới trạm cư trú khác tỉnh, nên nếu một trạm chết (như D8) sẽ ảnh hưởng tới nhiều bệnh nhân hơn ở các bệnh viện tỉnh khác; đồng thời với truy vấn dạng Q3 kéo dài cả năm (~3.540 dòng từ 3 trạm xa), khối lượng dữ liệu kéo qua mạng tăng gấp 4 lần.

---

### A.5. N5 — Dung lượng `jsonb` so với bản quan hệ, có và không có GIN

#### Số liệu thực đo trên CSDL đối chứng `ref` (80.000 lượt khám)

Đo bằng `scripts/bench.py` (`results/n5_storage.csv` và `results/n5_gin.csv`). Hai chỉ mục GIN thử nghiệm được tạo và đo trong một giao dịch có `force_rollback=True` để không làm thay đổi lược đồ gốc:

| Thành phần lưu trữ | Số dòng | Dung lượng (bytes) | `pg_size_pretty` | Ghi chú cách đo |
|---|---:|---:|---:|---|
| Cột `visit.result` (`jsonb`) | 80.000 | 13.230.835 | 13 MB | `sum(pg_column_size(result))` (~165 B/lượt) |
| Toàn bảng `visit` (tham khảo) | 80.000 | 19.939.328 | 19 MB | `pg_total_relation_size('visit')` (heap + PK + TOAST) |
| `visit_cardio` | 35.943 | 2.834.432 | 2.768 kB | `pg_total_relation_size` (heap + PK) |
| `visit_eye` | 28.068 | 2.154.496 | 2.104 kB | `pg_total_relation_size` (heap + PK) |
| `visit_eye_diagnosis` | 56.118 | 3.932.160 | 3.840 kB | `pg_total_relation_size` (heap + PK kép) |
| `visit_blood` | 15.989 | 1.384.448 | 1.352 kB | `pg_total_relation_size` (heap + PK) |
| `visit_blood_test` | 40.237 | 3.244.032 | 3.168 kB | `pg_total_relation_size` (heap + PK kép) |
| **Tổng 5 bảng quan hệ** | **176.355** | **13.549.568** | **13 MB** | **Lớn hơn cột `jsonb` 318.733 B (+2,4%)** |
| + GIN `jsonb_ops` (mặc định) | — | +2.998.272 | +2.928 kB | Tổng `jsonb` + GIN = **16,23 MB** (+19,8% so với quan hệ) |
| + GIN `jsonb_path_ops` | — | +2.506.752 | +2.448 kB | Nhỏ hơn `jsonb_ops` **16,4%**; tổng **15,74 MB** (+16,1%) |

Hiệu năng truy vấn containment `SELECT count(*) FROM public.visit WHERE result @> '{"ecg":{"rhythm":"afib"}}'` (khớp **2.154** lượt khám trên `ref`, 5 lần bỏ lần đầu, lấy trung vị):

| Chỉ mục GIN | Trung vị | 5 lần đo (ms) | Kế hoạch (`index_used`) | So với không GIN |
|---|---:|---|---|---|
| Không có (`none`) | **12,66 ms** | 13,83 · 15,45 · 12,66 · 12,66 · 12,51 | Seq Scan (`False`) | 1,0× |
| `jsonb_ops` | **1,65 ms** | 2,18 · 1,97 · 1,67 · 1,64 · 1,58 | Bitmap Index Scan (`True`) | **nhanh hơn 7,7×** |
| `jsonb_path_ops` | **2,40 ms** | 3,92 · 3,71 · 2,07 · 1,97 · 2,74 | Bitmap Index Scan (`True`) | **nhanh hơn 5,3×** |

#### Giải thích vì sao chênh lệch như vậy

1. **Vì sao không có GIN thì cột `jsonb` (13,23 MB) gần bằng, thậm chí hơi nhỏ hơn 5 bảng quan hệ (13,55 MB):**
   - `jsonb` bị thiệt ở chỗ phải **lặp lại tên khoá** (`"bp_systolic"`, `"diagnoses"`, `"tests"`, `"code"`, `"value"`, `"unit"`, …) trong từng bản ghi của 80.000 lượt khám và lưu số dưới dạng `numeric` trong cấu trúc nhị phân JSONB.
   - Tuy nhiên, bản quan hệ phải tách cấu trúc đa hình và hai mảng lồng (`diagnoses[]`, `tests[]`) thành **5 bảng với tổng 176.355 dòng** (gấp 2,2× số lượt khám). Trong PostgreSQL, mỗi dòng vật lý chịu **24 byte tuple header + căn lề 8 byte + 4 byte item pointer** (~4,9 MB chỉ riêng siêu dữ liệu dòng), lặp lại khoá ngoại `visit_id` (4 byte) ở mọi dòng con, và đặc biệt `pg_total_relation_size` bao gồm cả **5 chỉ mục B-tree khoá chính** (riêng hai bảng mảng `visit_eye_diagnosis` 3.840 kB và `visit_blood_test` 3.168 kB đã chiếm **52,9%** tổng dung lượng quan hệ).
   - Ngoài ra cần lưu ý phạm vi phép đo: `sum(pg_column_size(result))` chỉ cộng phần payload của cột `result` (đã ghép chung trong tuple của bảng `visit`, không gánh thêm tuple header hay chỉ mục riêng), trong khi `pg_total_relation_size` cộng đủ heap và chỉ mục PK của 5 bảng con. Do hai hiệu ứng bù trừ nhau, dung lượng hai bên gần bằng nhau (~13 MB).
2. **Vì sao thêm GIN làm dung lượng `jsonb` vượt bản quan hệ ~16–20%, và vì sao `jsonb_path_ops` gọn hơn `jsonb_ops`:**
   - Chỉ mục GIN xây dựng bảng mục lục đảo (inverted index) cho các khoá và giá trị bên trong 80.000 tài liệu JSONB, cộng thêm **2,51–3,00 MB**.
   - **`jsonb_ops` (2.928 kB)** đánh chỉ mục riêng rẽ cho mọi tên khoá và mọi giá trị để hỗ trợ cả toán tử tồn tại khoá (`?`, `?&`, `?|`) lẫn containment (`@>`). **`jsonb_path_ops` (2.448 kB)** chỉ lưu giá trị băm (hash) của toàn bộ đường dẫn kèm giá trị đích để phục vụ `@>`, nên kích thước nhỏ hơn **16,4%**.
3. **Đánh đổi dung lượng – hiệu năng (liên hệ Q4/Q5):**
   - Với truy vấn khớp cấu trúc `@>`, GIN giảm thời gian từ 12,66 ms xuống 1,65–2,40 ms (nhanh hơn 5–7×) với chi phí bộ nhớ chỉ ~2,5–3,0 MB.
   - Tuy nhiên, GIN **không hỗ trợ phép so sánh khoảng số học** như `(result->>'bp_systolic')::int >= 140` trong Q4, và như đã phân tích ở N2, `postgres_fdw` cũng không đẩy được biểu thức ép kiểu này xuống trạm xa (Q4 chậm hơn Q5 ~4,5× khi không trễ: 388 ms so với 85 ms). Vì vậy `jsonb` phù hợp để thu gọn lược đồ bán cấu trúc và tìm khớp nhanh bằng `@>`, còn bản quan hệ vượt trội khi cần lọc khoảng, tổng hợp số học và đẩy phép tính xuống trạm xa.

---

## B. Dàn ý slide phần TV3 & khung ghép slide chung

Theo Mục 6 của đề, phần trình bày slide chỉ có **4 phút tập trung vào N1–N5** (demo D1–D8 có riêng 12 phút trước đó). TV3 phụ trách **ghép slide chung toàn nhóm** dựa trên bộ `docs/Thiet_ke_phan_tan_CS5104.pptx` của TV1 và dàn ý TV2:

### Dàn ý phần TV3 (~1,25 phút, 3 slide)
1. **Ứng dụng & vận hành (tóm tắt trực quan):** sơ đồ 3 máy + `make all` (52 s, 124 PASS); 2 ảnh chụp nhỏ cạnh nhau của Entry UI (`:8080`, 1 giao dịch, không chuyển trạm khi lỗi) và Dashboard (`:8090`, đọc thẳng từng trạm, làm mới ≤ 2 s).
2. **N4 — Liên vùng (~7,16%) & dự đoán ở 30%:** bảng 4 trạm (`7,34 / 7,11 / 7,02 / 6,98%`, tổng 5.724 lượt); thông điệp: Q3 kéo 77 dòng từ 3 trạm xa; ở 30% tăng lên ~301–323 dòng (vẫn 1 FETCH nhờ `fetch_size 10000`, Q1 vẫn 0 Foreign Scan, nhưng **30% lượt ghi phải qua mạng** và nhạy với lỗi trạm D8).
3. **N5 — `jsonb` so với 5 bảng quan hệ & GIN:** biểu đồ cột ngang so dung lượng (`13,23 MB` cột jsonb · `13,55 MB` 5 bảng quan hệ · `16,23 MB` +`jsonb_ops` · `15,74 MB` +`jsonb_path_ops`) kèm hộp hiệu năng `@>`: `12,66 → 1,65 ms` (7,7×) / `2,40 ms` (5,3×). Thông điệp: 176.355 dòng con + 5 PK B-tree bù trừ việc lặp key của jsonb; `jsonb_path_ops` gọn hơn 16,4% nhờ hash đường dẫn.

### Khung ghép slide toàn nhóm (~10–12 slide cho 4 phút)
- Slide 1: Bìa Nhóm 4 (GVHD TS. Cao Tiến Dũng; bổ sung MSSV cho cả 3 thành viên).
- Slide 2: Mục lục 3 phần: (1) Thiết kế phân tán & N1 — TV1 · (2) Truy vấn & hiệu năng N2, N3 — TV2 · (3) Ứng dụng, vận hành & N4, N5 — TV3.
- Slide 3–5 (TV1 — rút gọn từ `Thiet_ke_phan_tan_CS5104.pptx` cho kịp 4 phút): Nguyên tắc phân mảnh & cấp phát 3 máy · Khoá chính/CHECK/FK · **N1** độ lệch kích thước mảnh & 124 PASS.
- Slide 6–8 (TV2 — theo dàn ý `bao-cao-truy-van-hieu-nang.md` mục B): **N2** trạm chạm & Remote SQL · Gộp 2 giai đoạn Q2 (`930 → 78 ms`) · **N3** trễ 30 ms & số vòng khứ hồi.
- Slide 9–11 (TV3): Kiến trúc vận hành, Entry UI & Dashboard · **N4** liên vùng 7,16% → dự đoán 30% · **N5** dung lượng `jsonb` vs quan hệ & GIN.
- Slide 12: Tổng kết & sẵn sàng vấn đáp.

---

## C. Kịch bản demo D7–D8 (chuẩn bị cho buổi bảo vệ)

Mở sẵn trên máy A trước khi bắt đầu demo:
- Terminal 1: `make dash` → trình duyệt mở `http://<IP-A>:8090` (xếp nửa màn hình).
- Terminal 2: `make entry` → trình duyệt mở `http://<IP-A>:8080` (xếp nửa màn hình còn lại).
- Terminal 3 (máy A): dùng để chạy nhanh Q1, Q2, Q3 và `make check`.
- Terminal máy B: đứng sẵn trong thư mục repo để chạy `make site-down SITE=hcm` và `make site-up SITE=hcm`. (Tuỳ chọn rất trực quan cho D3, D4, D6, D7: mở thêm 1 terminal trên máy B chạy `make watch-sql SITE=hcm` và trên máy C chạy `make watch-sql SITE=cantho` để hiện live từng câu SQL từ máy A bắn sang kèm IP máy gọi — Q1 sẽ im lặng hoàn toàn, còn Q2/Q3/D7 hiện ngay câu lệnh; nhấn `Ctrl+C` trước khi chạy `make bench` để tự tắt log.)

Lệnh tiện dùng trên Terminal 3 (máy A):

```bash
q() { docker exec -i final_tayninh psql -U postgres hospital < sql/queries/$1.sql; }
```

| Demo | Thao tác thực hiện | Kết quả phải chỉ ra cho giảng viên |
|---|---|---|
| **D7a — Ghi 1 dòng vào máy B (`hcm`)** | Trên Entry UI (`:8080`), chọn trạm `hcm` (Máy B), *Bệnh nhân mới*, nhập họ tên, chọn BV thuộc TP.HCM, chuyên khoa `cardio` (`bp_systolic = 150`), bấm **Ghi vào trạm đích**. | Kết quả báo xanh: ghi vào **Máy B (`hcm`)**, hiện `patient_id = 2000001`, `visit_id = 2000001` (đúng dải `2.000.001–2.999.999`), `Liên vùng: Không`. Trong **≤ 2 s**, ô `TP. Hồ Chí Minh` trên Dashboard nháy sáng `+1` ở `patient`, `visit`, `visit_cardio`; bảng đối chiếu chuyển **màu vàng** (chênh đúng bằng cột *Dòng mới*); nhật ký hiện sự kiện `+1 dòng`. |
| **D7b — Ghi 1 dòng liên vùng để Q3 thấy ngay** | Vẫn chọn trạm `hcm` (Máy B), chọn *Bệnh nhân có sẵn* `2000001` (hoặc tạo mới), chọn **bệnh viện ở Tây Ninh** (VD: BV 1 Tây Ninh), ngày khám **`2026-03-15`** (tháng 3/2026 để rơi vào Q3!), chuyên khoa `eye` (chọn 2 chẩn đoán), bấm **Ghi vào trạm đích**. Sau đó chạy `q q3 \| tail -3` trên máy A. | Entry báo `Liên vùng: Có (bệnh viện: Tây Ninh)`, vẫn ghi vào **Máy B (`hcm`)** với `visit_id = 2000002`. Dashboard ô `hcm` tăng `+1` ở `visit`, `visit_eye`, `+2` ở `visit_eye_diagnosis`. Chạy Q3 tại `tayninh` thấy tổng dòng tăng từ **1.436 → 1.437** (chứng minh Q3 đọc được dòng liên vùng mới từ máy B). |
| **D7c — Thêm ngẫu nhiên 100 dòng & kiểm lại D2** | Ở khung *Thêm ngẫu nhiên N dòng*, chọn **Cả 4 trạm (chia vòng tròn)**, `N = 100`, seed `731905`, bấm gửi. Chờ hoàn tất (~1–2 s), rồi chạy `make check` trên Terminal 3. | Mỗi trạm nhận đúng **25 lượt khám** (tổng 100) kèm bản quan hệ và đơn thuốc; cả 4 ô Dashboard cập nhật ≤ 2 s. Chạy `make check` thoát mã **0 (PASS)**: toàn bộ 3 quy tắc cho dữ liệu gốc, rời nhau toàn hệ, dải ID mới từng trạm, 9 FK, `jsonb ↔ quan hệ` (gồm cả dòng mới) đều **PASS**; mục so Q1–Q5 với `ref` in `SKIP (N dòng mới; chạy make load để so lại)`. |
| **D8a — Tắt trạm `hcm` trên máy B** | Trên **máy B**: chạy `make site-down SITE=hcm`. | Trong **≤ 2 s**, ô `TP. Hồ Chí Minh` trên Dashboard chuyển **đỏ** (*Mất kết nối*), giữ số đếm cũ làm tham khảo nhưng **không cộng vào tổng 4 trạm** (cột tổng thành `—`); nhật ký ghi *"TP. Hồ Chí Minh: Mất kết nối"*. |
| **D8b — Thử nhập liệu & chạy Q1, Q2 khi `hcm` chết** | (1) Trên Entry UI, chọn trạm `hcm` (hoặc bấm ghi vào `hcm`). (2) Trên Terminal 3 chạy `q q1`, rồi chạy `q q2`. | (1) Entry báo **đỏ** rõ tên trạm `hcm`, Máy B, `IP:5434`: *"Không kết nối được trạm đích. Không có dữ liệu nào được ghi. Không chuyển sang trạm khác."* (2) **Q1 vẫn chạy bình thường** (chỉ đọc `tayninh`); **Q2 báo lỗi** `could not connect to server "hcm"`. |
| **D8c — Bật lại trạm `hcm` trên máy B** | Trên **máy B**: chạy `make site-up SITE=hcm` (chờ `healthy`). Sau đó chạy lại `q q2` trên Terminal 3. | Trong **≤ 2 s**, ô `TP. Hồ Chí Minh` chuyển lại **xanh**, nhật ký ghi *"Đã kết nối lại"*, bảng đối chiếu hiện lại tổng 4 trạm. Chạy **Q2 thành công trở lại** (và kết quả gồm cả các đơn thuốc mới nếu rơi vào năm 2025). |

**Khôi phục dữ liệu về trạng thái gốc sau khi tập demo:** chạy trên máy A:
```bash
make load && make link
```
*(Không chạy `make down` nếu không muốn xoá volume và phải dựng lại từ đầu.)*

---

## D. Câu hỏi vấn đáp (phần TV3)

**1. Giao diện giữ nhất quán giữa `visit.result` (jsonb) và 5 bảng quan hệ bằng cách nào? CHECK có làm thay được không?**
Không — `CHECK` trong PostgreSQL chỉ đọc được một dòng của bảng đang ghi, không đối chiếu được sang bảng khác. Hệ thống kết hợp 3 lớp: (i) `visit_result_ck` kiểm đủ key JSON theo `specialty` ngay ở tầng CSDL; (ii) `scripts/entry.py` chiếu cùng một dict `result` thành `Jsonb(result)` và các dòng `visit_cardio`/`visit_eye*`/`visit_blood*` rồi ghi trong **một giao dịch duy nhất** (`with connection:`), lỗi ở bất kỳ bảng nào đều rollback toàn bộ; (iii) `make check` chạy truy vấn kiểm khớp cả trường vô hướng lẫn mảng (`diagnoses`, `tests`) trên toàn bộ dòng gốc và dòng mới.

**2. Vì sao khi trạm `hcm` chết (D8), giao diện báo lỗi chứ không ghi tạm sang `tayninh`?**
Ghi sang `tayninh` sẽ vi phạm trực tiếp ràng buộc 1 (dữ liệu sai vùng), vi phạm `patient_frag_ck` (CHECK từ chối `home_province = 'hcm'` ở trạm `tayninh`), làm hỏng tính cục bộ của khoá ngoại `visit.patient_id`, và sinh ID thuộc dải sai (`1.xxx.xxx` thay vì `2.xxx.xxx`). Do đó theo yêu cầu đề, khi trạm đích mất kết nối, giao diện phải từ chối và giữ nguyên trạng thái sạch.

**3. Dashboard có đi qua `postgres_fdw` không? Vì sao đảm bảo cập nhật ≤ 2 giây kể cả khi mạng treo?**
Không — `scripts/dashboard.py` mở 5 luồng nền đọc trực tiếp từng DB (`tayninh`, `hcm`, `cantho`, `dongnai`, `ref`) ở chế độ chỉ đọc (`default_transaction_read_only=on`). Nếu đọc qua `postgres_fdw` ở `tayninh`, chỉ cần một trạm xa chết thì truy vấn trên `all_*` sẽ lỗi toàn bộ, không hiển thị được trạng thái riêng từng trạm. Để đạt ≤ 2 s, mỗi luồng poll chu kỳ 1 s với `connect_timeout=1 s`, `statement_timeout=800 ms`, `tcp_user_timeout=1000 ms`, và có luồng `watch_freshness` tự chuyển trạm sang đỏ ngay khi quá `STALE_AFTER = 2,0 s` không nhận được phản hồi mới.

**4. Vì sao bảng đối chiếu của Dashboard không thay trạm chết bằng 0?**
Nếu coi trạm chết là 0 dòng thì tổng 4 trạm sẽ tụt xuống sai lệch hàng trăm nghìn dòng và hiển thị chênh lệch giả so với `ref`. Khi thiếu bất kỳ trạm nào, `summarize()` trả `None` (hiển thị `—`) và chỉ giữ số đếm cũ ngay trong ô trạm đó với cảnh báo tham khảo.

**5. `tc netem` đặt ở đâu? Vì sao không làm chậm Q1?**
`scripts/delay.sh` chỉ gắn `tc qdisc prio` + `netem delay 30ms` trên card `eth0` bên trong container `final_tayninh` và lọc gói bằng `u32` theo TCP `dport` của 3 trạm xa (`5434`, `5435`, `5436` đọc từ `deploy.toml`). Q1 chạy hoàn toàn cục bộ trong `final_tayninh` (không gửi gói ra cổng 5434–5436), nên thời gian Q1 gần như không đổi (2,7 → 2,6 ms).

**6. Vì sao bỏ SSH trong `make all`? Đổi sang 3 laptop khác có khó không?**
Bỏ SSH để đúng mô hình Phụ lục B Tập 2 / `cs5104_labs/lan` và tránh phụ thuộc cấu hình SSH key/server trên 2 laptop Windows WSL2. Khi đổi máy chỉ cần chạy `make ip` trên từng máy, sửa đúng 3 dòng `ip` trong `deploy.toml`, máy B/C chạy `make up MACHINE=B|C`, rồi máy A chạy `make all` (`make wait` tự kiểm kết nối tới đủ 5 cổng qua IP).

**7. Tại sao tỉ lệ liên vùng ~7% lại ảnh hưởng Q3, và nếu tăng lên 30% thì sao?**
Vì `visit` chia dẫn xuất theo tỉnh cư trú bệnh nhân còn Q3 lọc theo tỉnh bệnh viện Tây Ninh, nên 77 lượt khám tháng 3/2026 của bệnh nhân tỉnh khác nằm ở 3 trạm xa. Nếu tăng lên 30%, Q3 kéo ~301–323 dòng từ 3 trạm xa (chiếm ~22–23% Q3), nhưng vẫn ≪ `fetch_size 10000` nên vẫn 1 vòng `FETCH`/trạm và thời gian Q3 hầu như không tăng; Q1 vẫn 0 Foreign Scan; ảnh hưởng lớn nhất là 30% lượt ghi từ bệnh viện phải đi qua mạng sang trạm cư trú và dễ bị gián đoạn khi trạm đó chết.

**8. Vì sao không có GIN thì cột `jsonb` (13,2 MB) lại hơi nhỏ hơn 5 bảng quan hệ (13,5 MB)? `jsonb_ops` khác gì `jsonb_path_ops`?**
Cột `jsonb` lặp lại tên khoá ở mỗi dòng nhưng chỉ là payload nằm gọn trong 80.000 dòng `visit`; còn 5 bảng quan hệ phải lưu **176.355 dòng** (mỗi dòng tốn 24 byte tuple header + căn lề + lặp `visit_id`) kèm **5 chỉ mục B-tree khoá chính** (riêng 2 bảng mảng con chiếm hơn nửa dung lượng). Khi thêm GIN, `jsonb_ops` (+2.928 kB) lập chỉ mục cả tên khoá lẫn giá trị để hỗ trợ `?`, `?&`, `?|`, `@>`; còn `jsonb_path_ops` (+2.448 kB, nhỏ hơn 16,4%) chỉ hash đường dẫn + giá trị cho `@>`. Cả hai đều tăng tốc `@>` mạnh (12,66 → 1,65 / 2,40 ms), nhưng không dùng được cho điều kiện khoảng `>= 140` trong Q4.

**9. Sau khi nhập thêm dòng ở D7, vì sao `make check` vẫn PASS mà không báo sai vì lệch với `ref`?**
CSDL `ref` là ảnh chụp tập trung tại thời điểm `make load`. Trong `scripts/check.py`, kiểm tra đầy đủ/tái tạo so với `ref` lọc trên tập ID gốc (`patient_id ≤ 20000`, `visit_id ≤ 80000`, `prescription_id ≤ 200000`); còn dòng mới vẫn bị kiểm tra nghiêm ngặt về rời nhau toàn hệ, đúng dải ID của trạm lưu, đúng vùng, đủ 9 FK và khớp `jsonb ↔ quan hệ`. Riêng mục so Q1–Q5 với `ref` được chuyển sang `SKIP` kèm số dòng mới để tránh báo lỗi giả.
