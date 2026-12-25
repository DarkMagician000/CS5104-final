# ĐỀ 1: HỒ SƠ KHÁM BỆNH LIÊN TỈNH

> **Bản nháp cũ (3 máy, số đo 2026-11-17).** Hệ nay chạy trên 2 máy và đã đo lại ngày 24–25/12/2026. Số liệu và cách giải thích chính thức nằm ở [`bao-cao/bao-cao.pdf`](bao-cao/bao-cao.pdf); riêng N3: mỗi vòng tăng 35 ms, 13 vòng ≈ 455 ms, không còn là 390 ms.

**THIẾT KẾ PHÂN TÁN**

CS5104 · Project cuối kỳ · k = 4 trạm PostgreSQL 18 · seed 731905

## 1. Lược đồ và nguyên tắc thiết kế

Lược đồ tập trung có 10 bảng và 9 khóa ngoại trực tiếp. Gồm hospital, drug, patient, visit, prescription, và năm bảng là bản quan hệ của cột jsonb visit.result: visit_cardio, visit_eye, visit_blood, visit_eye_diagnosis, visit_blood_test. Dữ liệu lab có 20.000 bệnh nhân, 80.000 lượt khám, 200.000 dòng đơn thuốc, tổng 476.885 dòng. Theo đề, mỗi trạm giữ nguyên tên bảng và cột gốc; nhóm chỉ thêm index, CHECK, view và sequence.

Nguyên tắc xuyên suốt: hồ sơ đi theo người bệnh. Bệnh nhân được chia theo tỉnh cư trú; mọi dữ liệu thuộc về bệnh nhân (lượt khám, đơn thuốc, kết quả khám) nằm cùng trạm với họ; hai bảng danh mục nhỏ được chép ra mọi trạm. Nhờ vậy cả 9 khóa ngoại đều có cha và con trong cùng một trạm.

## 2. Phân mảnh

| **Bảng**                                           | **Cách chia**  | **Chia theo**            | **Dòng**                           |
|----------------------------------------------------|----------------|--------------------------|------------------------------------|
| patient                                            | ngang chính    | home_province            | 20.000                             |
| visit                                              | ngang dẫn xuất | patient (qua patient_id) | 80.000                             |
| prescription, visit_cardio, visit_eye, visit_blood | ngang dẫn xuất | visit (qua visit_id)     | 200.000 / 35.943 / 28.068 / 15.989 |
| visit_eye_diagnosis                                | ngang dẫn xuất | visit_eye                | 56.118                             |
| visit_blood_test                                   | ngang dẫn xuất | visit_blood              | 40.237                             |
| hospital, drug                                     | sao chép       | cả 4 trạm                | 30 / 500                           |

**Không chia dọc.** Bốn vùng có cùng nghiệp vụ (tỉ lệ chuyên khoa 45/35/20 như nhau ở mọi tỉnh), không có nhóm cột nào chỉ một vùng dùng, và chia dọc visit sẽ buộc Q1 phải nối các mảnh. Cặp jsonb và năm bảng quan hệ là hai cách lưu cùng một dữ liệu do đề cho sẵn, không phải mảnh dọc.

**Phân mảnh ngang chính: patient.** Cột home_province có đúng 4 giá trị, trùng 4 trạm: patient_tayninh = σ(home_province = 'tayninh') patient, tương tự cho hcm, cantho, dongnai (6.819 / 7.172 / 3.683 / 2.326 dòng). Trên mỗi trạm, mảnh vẫn mang tên bảng gốc patient.

**Phân mảnh ngang dẫn xuất.** visit dẫn xuất theo patient bằng semijoin: visit_tayninh = visit ⋉ patient_tayninh. Các bảng con tiếp tục dẫn xuất theo cha trực tiếp, theo chuỗi patient → visit → {prescription, visit_cardio, visit_eye, visit_blood} → {visit_eye_diagnosis, visit_blood_test}. Mỗi dòng con có đúng một cha và cha nằm ở đúng một mảnh, nên dòng con rơi vào đúng một mảnh. Điều kiện là khóa ngoại phải đúng, và bộ sinh dữ liệu bảo đảm không có dòng mồ côi.

**Vì sao visit chia theo bệnh nhân mà không theo bệnh viện.** Một lượt khám có hai tỉnh: tỉnh cư trú của bệnh nhân và tỉnh của bệnh viện. 92,84% lượt khám có hai tỉnh trùng nhau; 5.724 lượt (7,16%) là liên vùng. Giáo trình §2.4 yêu cầu chọn một bảng chủ theo phép nối dùng nhiều nhất, và Q1, Q2, Q4, Q5 đều nối visit với patient. Số đo cụ thể:

- **Q1** (bệnh nhân Tây Ninh, 3/2026, 1.464 lượt): chia theo bệnh nhân thì cả 1.464 lượt ở tayninh, không có Foreign Scan. Chia theo bệnh viện thì 105 lượt nằm ở trạm khác (hcm 41, cantho 36, dongnai 28), vi phạm ràng buộc "Q1 chạy trọn tại một trạm".

- **Khóa ngoại visit.patient_id:** chia theo bệnh nhân thì luôn cục bộ; chia theo bệnh viện thì 5.724 khóa ngoại trỏ sang trạm khác, không khai báo được.

- **Q4/Q5** (đếm bệnh nhân có huyết áp tâm thu ≥ 140): 248 trong 7.516 bệnh nhân có lượt cardio như vậy ở nhiều tỉnh, nên chia theo bệnh viện sẽ đếm trùng.

- **Cái giá:** Q3 (khám tại bệnh viện Tây Ninh) phải hỏi cả 4 trạm. Đề cũng gọi Q3 là truy vấn liên vùng.

## 3. Sao chép hospital và drug

Hai bảng này nhỏ (30 và 500 dòng), gần như chỉ đọc, nên theo giáo trình §2.7 được chép ra cả 4 trạm. Số liệu hỗ trợ:

- Mỗi trạm tham chiếu đủ 30/30 bệnh viện, nên chia hospital không giảm được dòng nào trạm cần.

- Chi phí sao chép là 1.590 dòng thêm, chiếm 0,33% tổng 476.885 dòng.

- Khóa ngoại visit.hospital_id và prescription.drug_code luôn cục bộ, kể cả với lượt khám liên vùng.

Nhược điểm: thêm bệnh viện hoặc thuốc mới phải ghi vào cả 4 trạm. Giao diện nhập liệu của đề không có thao tác này. Bản sao không vi phạm quy tắc rời nhau, vì quy tắc chỉ áp cho bảng bị chia.

## 4. Cấp phát lên 3 máy

| **Máy** | **Trạm**                                         | **Cổng**         | **Dòng**                 |
|---------|--------------------------------------------------|------------------|--------------------------|
| A       | tayninh (trung tâm), dongnai, CSDL đối chứng ref | 5433, 5436, 5437 | 217.708 (không tính ref) |
| B       | hcm                                              | 5434             | 171.493                  |
| C       | cantho                                           | 5435             | 89.274                   |

Mỗi trạm là một container PostgreSQL 18 (có iproute2 để giả lập trễ bằng tc netem), địa chỉ máy cấu hình tập trung trong deploy.toml. Lý do cấp phát:

- tayninh bắt buộc ở máy A cùng giao diện và dashboard.

- dongnai, mảnh nhỏ nhất, ghép cùng máy A. Trung tâm gọi trạm này qua cổng riêng như trạm ở máy khác, nên có cặp đo "cùng máy" (tayninh–dongnai) để so với "qua LAN" (tayninh–hcm, tayninh–cantho).

- hcm và cantho mỗi máy một trạm, nên khi tắt một trạm (D8) chỉ ảnh hưởng đúng một trạm.

- ref đặt cổng riêng 5437 để không đụng PostgreSQL có sẵn trên máy A.

## 5. Khóa chính duy nhất toàn hệ

PRIMARY KEY của mỗi trạm chỉ kiểm tra trùng trong dữ liệu của chính trạm đó. Nếu hai trạm cùng cấp số 20001 cho hai bệnh nhân khác nhau, mỗi trạm đều thấy hợp lệ nhưng all_patient có hai dòng cùng khóa. Giáo trình không có cơ chế sinh id cho postgres_fdw, nên nhóm tự đề xuất: **mỗi trạm một dải số riêng, một sequence cục bộ cấp số trong dải, và CHECK chặn số ngoài dải.**

| **Trạm** | **site_no** | **Dải ID mới**        |
|----------|-------------|-----------------------|
| tayninh  | 1           | 1.000.001 – 1.999.999 |
| hcm      | 2           | 2.000.001 – 2.999.999 |
| cantho   | 3           | 3.000.001 – 3.999.999 |
| dongnai  | 4           | 4.000.001 – 4.999.999 |

Mỗi trạm có ba sequence patient_id_seq, visit_id_seq, prescription_id_seq, khai báo START đầu dải, MAXVALUE cuối dải, NO CYCLE. Giao diện gọi nextval('\<bảng\>\_id_seq') trực tiếp và **không gắn DEFAULT vào cột**, để định nghĩa bảng giữ nguyên như CSDL đối chứng. CHECK mỗi trạm có dạng id \<= max gốc OR id BETWEEN đầu dải AND cuối dải, với id gốc lớn nhất là 20.000 (patient), 80.000 (visit), 200.000 (prescription).

Ba thành phần chống ba kiểu trùng khác nhau: sequence chống trùng khi nhiều phiên cùng chèn trên một trạm (nextval là nguyên tử, không khóa bảng); dải rời nhau chống trùng giữa các trạm mà không trạm nào phải hỏi trạm nào, nên tắt một máy vẫn không làm các trạm còn lại ngừng thêm dòng; CHECK chặn id gõ tay ngoài dải. ROLLBACK để lại lỗ trong dãy số, chấp nhận được vì khóa chỉ cần duy nhất. Các bảng con dùng lại visit_id của cha, còn hospital và drug không được thêm từ trạm.

Dòng mới lấy id theo dải của trạm lưu, tức tỉnh cư trú của bệnh nhân. Ví dụ bệnh nhân 14201 (Cần Thơ) khám tại bệnh viện 15 (TP.HCM): lượt khám được ghi vào cantho với visit_id = 3000001.

## 6. CHECK và khóa ngoại

Có ba loại CHECK, mỗi loại chặn một kiểu lỗi, cộng với khóa ngoại cục bộ.

- **CHECK mảnh** (patient_frag_ck): CHECK (home_province = '\<trạm\>') trên patient, chặn bệnh nhân của vùng khác bị ghi nhầm trạm.

- **CHECK dải khóa** (patient_id_ck, visit_id_ck, prescription_id_ck): chặn id ngoài dải của trạm.

- **CHECK jsonb** (visit_result_ck): visit.result phải có đủ key theo specialty (cardio: bp_systolic, bp_diastolic, heart_rate, ecg; eye: va_left, va_right, iop_mmhg, diagnoses; blood: wbc, rbc, glucose, tests); specialty khác bị từ chối. Mục đích là tránh một lượt cardio thiếu bp_systolic làm Q4 (đọc jsonb) và Q5 (đọc visit_cardio) cho kết quả khác nhau.

**Bảng dẫn xuất không có CHECK mảnh**, vì vị từ chia nằm ở bảng cha mà CHECK chỉ đọc được dòng đang ghi, và đề cấm thêm cột tỉnh. Thay vào đó, **khóa ngoại thật, cục bộ** bảo đảm đúng vùng bắc cầu: visit chỉ trỏ được tới patient của trạm đó, mà patient của trạm đã bị CHECK đúng tỉnh. Prescription và các bảng kết quả bắc cầu tiếp qua visit. Cách này chặt hơn bài lab, vốn chỉ khai PRIMARY KEY.

Cả 9 khóa ngoại đều có cha và con cùng trạm: 7 khóa trỏ vào mảnh dẫn xuất cùng trạm, 2 khóa (visit.hospital_id, prescription.drug_code) trỏ vào bản sao danh mục. Thử trên dữ liệu thật: ghi lượt khám của bệnh nhân 14201 (Cần Thơ) đúng vào cantho thì thành công, ghi nhầm vào hcm thì báo lỗi visit_patient_id_fkey, và chèn bệnh nhân Cần Thơ vào hcm thì báo patient_frag_ck.

Giới hạn: CHECK không so được giữa hai bảng, nên việc jsonb khớp với visit_cardio, visit_eye, visit_blood dựa vào giao diện ghi cả hai trong một giao dịch, cộng truy vấn so khớp trong make check.

Khóa ngoại bỏ qua giá trị NULL, nên một dòng visit có patient_id NULL không thuộc mảnh nào mà CSDL vẫn nhận. Truy vấn kiểm tra khóa ngoại trong make check (NOT EXISTS trên từng trạm) đếm dòng như vậy là vi phạm và báo FAIL, nên lỗi này được phát hiện sau khi nạp chứ không bị chặn lúc ghi.

## 7. Liên vùng: dòng nào buộc truy vấn đi qua mạng

Theo đặc điểm dữ liệu của đề, khoảng 5–10% lượt khám diễn ra ở bệnh viện khác tỉnh cư trú. Dữ liệu lab có **5.724 lượt (7,16%)**, thuộc 4.964 bệnh nhân. Theo thiết kế, các lượt này lưu ở trạm của tỉnh cư trú dù khám ở tỉnh khác, nên đây là các dòng buộc truy vấn đi qua mạng. Chỉ **Q3** (khám tại bệnh viện Tây Ninh) bị ảnh hưởng: dữ liệu chia theo bệnh nhân còn Q3 lọc theo bệnh viện, nên phải hỏi cả 4 trạm. Q1 chạy trọn tại tayninh; Q2, Q4, Q5 chạm 4 trạm vì gộp hoặc đếm trên toàn bộ bệnh nhân chứ không vì liên vùng. Bảng chi tiết và dự đoán khi tỉ lệ liên vùng tăng được trình bày ở N4.

## 8. Ba quy tắc phân mảnh: đầy đủ, tái tạo, rời nhau

**Lập luận thiết kế.** Với patient, bốn vị từ home_province phủ hết các giá trị nên **đầy đủ**, loại trừ nhau nên **rời nhau**, và UNION ALL bốn mảnh ra đúng bảng gốc nên **tái tạo được**. Với các bảng dẫn xuất, ba tính chất kế thừa từ bảng cha qua khóa ngoại, như đã nêu ở mục 2.

**Kiểm bằng truy vấn trong make check**, chạy trên view all\_\* của trạm trung tâm:

- **Đầy đủ và tái tạo:** so all\_\<bảng\> với CSDL đối chứng ref theo thứ tự khóa chính, cho 8 bảng bị chia; thiếu dòng, thừa dòng hay lệch giá trị đều báo FAIL. Phép so chỉ áp cho dòng có id gốc, vì ref là ảnh chụp lúc nạp.

- **Rời nhau:** GROUP BY \<khóa\> HAVING count(\*) \> 1 trên all\_\<bảng\> phải ra 0 dòng, với khóa kép được xử lý đúng cho visit_eye_diagnosis và visit_blood_test.

- **Đúng vùng và khóa ngoại:** mỗi trạm chỉ chứa bệnh nhân đúng tỉnh; số dòng con mồ côi của cả 9 khóa ngoại phải bằng 0 trên từng trạm.

- **Bản sao:** hospital và drug ở 4 trạm phải giống ref từng dòng.

- **Dòng mới:** sau khi nhập thêm dữ liệu, id mới phải nằm trong dải của trạm đang lưu; các kiểm tra khác vẫn áp dụng.

Kết quả trên hệ chạy đủ 3 máy: make all thoát mã 0 với 124 kiểm tra PASS, 0 FAIL.

## 9. N1: Số dòng mỗi mảnh và vì sao lệch nhau

**Nguyên nhân.** Bộ sinh dữ liệu bốc tỉnh cư trú của mỗi bệnh nhân theo trọng số \[0.34, 0.36, 0.18, 0.12\] (đề đã nêu các tỉ lệ này theo tỉnh cư trú: 0,34 / 0,36 / 0,18 / 0,12). Vì bốc ngẫu nhiên với seed cố định, tỉ lệ thực tế lệch nhẹ so với trọng số (dongnai là 11,6% thay vì 12%), nên kích thước mảnh lệch theo tỉ lệ dân số, không do thiết kế phân mảnh gây ra. Mỗi lượt khám chọn bệnh nhân đều nhau, nên visit và prescription lệch theo cùng tỉ lệ.

| **Dòng mỗi mảnh**          | **tayninh**   | **hcm**       | **cantho**    | **dongnai**   | **Tổng** |
|----------------------------|---------------|---------------|---------------|---------------|----------|
| patient                    | 6.819 (34,1%) | 7.172 (35,9%) | 3.683 (18,4%) | 2.326 (11,6%) | 20.000   |
| visit                      | 26.907        | 28.697        | 14.936        | 9.460         | 80.000   |
| prescription               | 67.213        | 71.622        | 37.379        | 23.786        | 200.000  |
| hospital + drug (bản sao)  | 530           | 530           | 530           | 530           | 530 × 4  |
| Tổng mỗi trạm (cả 10 bảng) | 160.587       | 171.493       | 89.274        | 57.121        | 478.475  |

**Mức lệch.** Mảnh patient lớn nhất (hcm) gấp khoảng 3,1 lần mảnh nhỏ nhất (dongnai). Theo máy, máy A giữ 217.708 dòng còn máy C giữ 89.274 dòng, lệch khoảng 2,4 lần.

**Vì sao không cân bằng lại.** Vị từ chia là tỉnh cư trú, một ý nghĩa nghiệp vụ mà đề yêu cầu ("mỗi trạm giữ dữ liệu của vùng mình"). Chuyển bệnh nhân giữa các trạm để cân số dòng sẽ làm sai dữ liệu đúng vùng, phá patient_frag_ck, và làm Q1 (bệnh nhân Tây Ninh) không còn chạy trọn tại một trạm. Độ lệch này cũng phản ánh thực tế: tỉnh đông dân có nhiều hồ sơ hơn.

**Hệ quả và cách giảm nhẹ.**

- Q1 chỉ chạm tayninh (6.819 bệnh nhân, 26.907 lượt khám), không phụ thuộc kích thước các mảnh khác.

- Q2 và Q5 gộp trước ở từng trạm (gộp hai giai đoạn), nên trạm nào trả về cũng chỉ vài dòng; mảnh lớn tốn thời gian tính hơn nhưng không làm tăng lượng dữ liệu truyền qua mạng.

- Việc đặt dongnai, mảnh nhỏ nhất, cùng máy A với tayninh làm tải giữa máy A (217.708 dòng) và hai máy B, C (260.767 dòng) khá gần nhau, thay vì dồn hết mảnh lớn lên một máy.

- Dải ID mỗi trạm có 999.999 số mới cho mỗi bảng, nên trạm nào cũng không hết số dù mảnh lệch.

**Nguồn số liệu.** Bảng ở mục này, chỉ liệt kê ba bảng lớn nhất, lấy từ results/n1_fragments.csv, file đếm số dòng từng bảng ở 4 trạm và ở ref. Tổng bốn mảnh của mỗi bảng bị chia khớp ref ở cả 8 bảng; hospital và drug có 30 và 500 dòng ở cả 4 trạm, bằng ref. ref có 476.885 dòng; dòng tổng mỗi trạm cộng cả 10 bảng, gồm năm bảng kết quả khám không liệt kê ở trên (visit_cardio 35.943, visit_eye 28.068, visit_blood 15.989, visit_eye_diagnosis 56.118, visit_blood_test 40.237 dòng ở ref), nên cộng lại là 478.475, chênh 1.590 dòng đúng bằng 3 bản sao thêm của hospital và drug (3 × 530).
