-- 테스트 방을 2개 존(Z1 우측 / Z2 좌측)과 책장 2면으로 재구성합니다. (2026-08-12 배치)
--   존:   Z1 우측 통로 / Z2 좌측 통로   (Z3는 삭제)
--   책장: 200 종교 → Z1 / 800 문학 → Z2  (000·100은 삭제)
-- 이전 3존 시드(test-room-3zones.sql)를 실행한 DB에서 이어 실행할 수 있습니다.
-- 여러 번 실행해도 같은 결과가 되도록(멱등) 작성했으며, 책장 id를 유지해 도서 연결을 보존합니다.
--
-- 좌표계: **FE 평면도(assets/map.png) 1000x600 픽셀, 좌상단 원점.**
-- 값은 평면도의 색 영역을 캔버스 픽셀 스캔으로 실측했습니다 (청록=통로, 진회색=서가).

START TRANSACTION;

-- ─────────────────────────────────────────────────────────────
-- 1. 지도 — 격자는 평면도에 맞춰 1000x600 고정
-- ─────────────────────────────────────────────────────────────

SET @map_name = '테스트 도서관';

INSERT INTO library_maps (
    name, image_url, resolution, origin_x, origin_y, width, height
) VALUES (
    @map_name, '/maps/test-room.png', 0.010000, 0.000000, 0.000000, 1000, 600
)
ON DUPLICATE KEY UPDATE
    id     = LAST_INSERT_ID(id),
    width  = VALUES(width),
    height = VALUES(height);

SET @map_id = LAST_INSERT_ID();

-- ⚠️ 평면도가 바뀌면 world→픽셀 아핀은 무효다 (그림의 배치·여백이 달라져 대응이 깨진다).
-- pixels 모드(BE 무변환)에서는 쓰이지 않으므로 비워 두고, meters 모드로 실카트를 붙이기 전
-- scripts/calibrate_map_transform.py 3점 캘리브레이션으로 다시 채울 것.
UPDATE library_maps SET
    affine_a11 = NULL, affine_a12 = NULL,
    affine_a21 = NULL, affine_a22 = NULL,
    affine_tx  = NULL, affine_ty  = NULL
WHERE id = @map_id;

-- ─────────────────────────────────────────────────────────────
-- 2. 존 2개 (Z1·Z2) — 평면도의 청록 통로
--    용도는 카트 현재 구역 판정(LED·정리 대상). code는 FE zones.ts의 ZONE_CODES와 같아야 한다.
--    존끼리 겹치지 않게 할 것: ZoneLocator가 첫 매칭을 쓰므로 겹치면 판정이 임의가 된다.
-- ─────────────────────────────────────────────────────────────

INSERT INTO zones (map_id, code, name, polygon_json) VALUES
    (@map_id, 'Z1', '우측 통로', '[[826,11],[988,11],[988,588],[826,588]]'),
    (@map_id, 'Z2', '좌측 통로', '[[17,12],[550,12],[550,589],[17,589]]')
ON DUPLICATE KEY UPDATE
    name         = VALUES(name),
    polygon_json = VALUES(polygon_json);

SET @z1_id = (SELECT id FROM zones WHERE map_id = @map_id AND code = 'Z1');
SET @z2_id = (SELECT id FROM zones WHERE map_id = @map_id AND code = 'Z2');

-- ─────────────────────────────────────────────────────────────
-- 3. 도서-책장 연결 해제 (이 지도의 책장에 대해서만)
--    8번에서 청구기호 기준으로 다시 연결한다. 없어진 책장(000·100)에 걸려 있던 사본은
--    여기서 끊겨 bookshelf_id = NULL로 남는다.
-- ─────────────────────────────────────────────────────────────

UPDATE book_copies AS book_copy
JOIN bookshelves AS bookshelf ON bookshelf.id = book_copy.bookshelf_id
JOIN zones       AS zone      ON zone.id = bookshelf.zone_id
SET book_copy.bookshelf_id = NULL
WHERE zone.map_id = @map_id;

-- ─────────────────────────────────────────────────────────────
-- 4. 쓰지 않는 책장 삭제 (이 지도 한정) — 범위 → 책장 순서.
--    남길 책장을 옮기기 전에 지운다: (zone_id, shelf_number) 유니크 키 충돌을 피하기 위함.
-- ─────────────────────────────────────────────────────────────

DELETE bookshelf_range
FROM bookshelf_ranges AS bookshelf_range
JOIN bookshelves AS bookshelf ON bookshelf.id = bookshelf_range.bookshelf_id
JOIN zones       AS zone      ON zone.id = bookshelf.zone_id
WHERE zone.map_id = @map_id
AND bookshelf.shelf_number NOT IN ('200', '800');

DELETE bookshelf
FROM bookshelves AS bookshelf
JOIN zones AS zone ON zone.id = bookshelf.zone_id
WHERE zone.map_id = @map_id
AND bookshelf.shelf_number NOT IN ('200', '800');

-- ─────────────────────────────────────────────────────────────
-- 5. 남길 책장 2면을 새 존으로 이동 (id 유지 → 작업·이력이 끊기지 않음)
--    좌표는 평면도의 서가 면 중심 (블록 x 568~813을 690에서 나눈 두 면, y 185~380)
-- ─────────────────────────────────────────────────────────────

UPDATE bookshelves
SET
    zone_id = CASE shelf_number WHEN '200' THEN @z1_id WHEN '800' THEN @z2_id END,
    x       = CASE shelf_number WHEN '200' THEN 752.000000 WHEN '800' THEN 629.000000 END,
    y       = 283.000000
WHERE shelf_number IN ('200', '800')
AND zone_id IN (SELECT id FROM zones WHERE map_id = @map_id);

-- ─────────────────────────────────────────────────────────────
-- 6. 쓰지 않는 존 삭제 (Z3 등)
--    카트가 그 존을 가리키면 FK가 걸리므로 먼저 떼어낸다. 임의의 존으로 옮기지 않고
--    NULL로 둔다 — 다음 위치 수신 때 다시 판정된다.
-- ─────────────────────────────────────────────────────────────

UPDATE carts
SET current_zone_id = NULL
WHERE current_zone_id IN (
    SELECT id FROM zones WHERE map_id = @map_id AND code NOT IN ('Z1', 'Z2')
);

DELETE FROM zones
WHERE map_id = @map_id
AND code NOT IN ('Z1', 'Z2');

-- ─────────────────────────────────────────────────────────────
-- 7. 책장 2면 확정 (빈 DB면 생성, 5번을 거친 DB면 이름·순서만 갱신)
-- ─────────────────────────────────────────────────────────────

INSERT INTO bookshelves (zone_id, shelf_number, name, x, y, display_order) VALUES
    (@z1_id, '200', '200 종교', 752.000000, 283.000000, 0),
    (@z2_id, '800', '800 문학', 629.000000, 283.000000, 1)
ON DUPLICATE KEY UPDATE
    name          = VALUES(name),
    x             = VALUES(x),
    y             = VALUES(y),
    display_order = VALUES(display_order);

-- ─────────────────────────────────────────────────────────────
-- 8. 책장 담당 범위 + 도서 연결 재구성 (KDC 백단위 한 구간)
-- ─────────────────────────────────────────────────────────────

DELETE bookshelf_range
FROM bookshelf_ranges AS bookshelf_range
JOIN bookshelves AS bookshelf ON bookshelf.id = bookshelf_range.bookshelf_id
JOIN zones       AS zone      ON zone.id = bookshelf.zone_id
WHERE zone.map_id = @map_id;

INSERT INTO bookshelf_ranges (bookshelf_id, start_number, end_number)
SELECT
    bookshelf.id,
    CAST(bookshelf.shelf_number AS DECIMAL(10, 5)),
    CAST(bookshelf.shelf_number AS DECIMAL(10, 5)) + 99.99999
FROM bookshelves AS bookshelf
JOIN zones AS zone ON zone.id = bookshelf.zone_id
WHERE zone.map_id = @map_id;

-- 사본의 청구기호에서 KDC 분류번호를 뽑아 담당 책장에 연결한다.
-- 책장이 없는 분류(200·800 외)의 사본은 3번에서 끊긴 채 NULL로 남는다.
UPDATE book_copies AS book_copy
JOIN bookshelves AS bookshelf
  ON bookshelf.shelf_number = LPAD(
        FLOOR(
            CAST(
                REGEXP_SUBSTR(book_copy.call_number, '[0-9]{3}(\\.[0-9]+)?') AS DECIMAL(10, 5)
            ) / 100
        ) * 100,
        3,
        '0'
    )
JOIN zones AS zone
  ON zone.id = bookshelf.zone_id
 AND zone.map_id = @map_id
SET book_copy.bookshelf_id = bookshelf.id
WHERE REGEXP_SUBSTR(book_copy.call_number, '[0-9]{3}(\\.[0-9]+)?') IS NOT NULL;

COMMIT;

-- ─────────────────────────────────────────────────────────────
-- 확인
-- ─────────────────────────────────────────────────────────────

SELECT id, code, name, polygon_json FROM zones WHERE map_id = @map_id ORDER BY code;

SELECT
    zone.code AS zone_code,
    bookshelf.id AS bookshelf_id,
    bookshelf.shelf_number,
    bookshelf.name,
    bookshelf.x,
    bookshelf.y,
    COUNT(book_copy.id) AS book_copy_count
FROM bookshelves AS bookshelf
JOIN zones AS zone ON zone.id = bookshelf.zone_id
LEFT JOIN book_copies AS book_copy ON book_copy.bookshelf_id = bookshelf.id
WHERE zone.map_id = @map_id
GROUP BY bookshelf.id, bookshelf.shelf_number, bookshelf.name,
         bookshelf.x, bookshelf.y, zone.code
ORDER BY bookshelf.display_order;
