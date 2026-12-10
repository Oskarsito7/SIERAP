-- =============================================================================
-- SIERAP · demo-1-veronica.sql — Demostración de procedimientos y disparadores
-- =============================================================================
-- Requisito, sobre la misma base: 01-schema.sql + V12..V14, 02-seed-dev.sql,
-- 05-procedimientos.sql y 06-disparadores.sql.
--
-- Cómo ejecutarlo en pgAdmin: Query Tool sobre sierap_demo → abrir este archivo →
-- F5. Todo lo que pasa se lee en la pestaña Messages, paso por paso.
--
-- NO DEJA RASTRO: corre dentro de BEGIN ... ROLLBACK, así que se puede repetir
-- cuantas veces se quiera y la base queda igual que antes. Para conservar lo que
-- crea (el momento copiado, el grupo y la evaluación), cambiar la última línea
-- ROLLBACK por COMMIT.
--
-- Recorrido (el ciclo de vida de un momento, ADR-012):
--   1. Periodo destino        5. Lanzar sin fechas (rechazado)
--   2. Copiar el Momento 1    6. Fechas, grupo e integrantes
--   3. Copiar otra vez        7. Lanzar (primero pide confirmar, luego lanza)
--   4. Pesos > 100 %          8. Evaluación: notas válidas e inválidas + bitácora
--
-- Los pasos marcados "RECHAZADO (esperado)" son errores provocados a propósito:
-- muestran que la base de datos bloquea la operación. Cada intento fallido se
-- deshace solo (bloque BEGIN ... EXCEPTION) y la demostración sigue.
-- =============================================================================

BEGIN;

DO $demo$
DECLARE
    v_periodo      VARCHAR(20);
    v_inicio       DATE;
    v_limite_upc   DATE;
    v_momento      BIGINT;
    v_grupo        BIGINT;
    v_eval         BIGINT;
    v_edwin        BIGINT;
    v_natalia      BIGINT;
    v_miguel       BIGINT;
    v_oscar        BIGINT;
    v_crit         BIGINT;
    v_nivel        BIGINT;
    v_puntaje      NUMERIC(5, 2);
    v_nivel_otro   BIGINT;
    v_crit_viejo   BIGINT;
    v_nivel_viejo  BIGINT;
    v_puntaje_v    NUMERIC(5, 2);
    v_suma         NUMERIC(7, 2);
    v_fila         RECORD;
    v_faltan       TEXT;
BEGIN
    -- -------------------------------------------------------------------------
    RAISE NOTICE '==================================================================';
    RAISE NOTICE 'PASO 0 · Base "%" (usuario %), %', current_database(), current_user, CURRENT_DATE;
    -- -------------------------------------------------------------------------
    SELECT string_agg(o.nombre, ', ') INTO v_faltan
    FROM (VALUES ('sp_copiar_momento'), ('sp_lanzar_momento'), ('sp_agregar_integrante')) AS o (nombre)
    WHERE NOT EXISTS (SELECT 1 FROM pg_proc p WHERE p.proname = o.nombre);
    IF v_faltan IS NOT NULL THEN
        RAISE EXCEPTION 'Faltan procedimientos en esta base: %.', v_faltan
            USING HINT = 'Ejecute primero bd/05-procedimientos.sql sobre esta misma base.';
    END IF;

    SELECT string_agg(o.nombre, ', ') INTO v_faltan
    FROM (VALUES ('trg_criterion_grade_validar'), ('trg_evaluation_bitacora'),
                 ('trg_evaluator_weight_suma'), ('trg_moment_teacher_weight_suma')) AS o (nombre)
    WHERE NOT EXISTS (SELECT 1 FROM pg_trigger t WHERE t.tgname = o.nombre);
    IF v_faltan IS NOT NULL THEN
        RAISE EXCEPTION 'Faltan disparadores en esta base: %.', v_faltan
            USING HINT = 'Ejecute primero bd/06-disparadores.sql sobre esta misma base.';
    END IF;

    SELECT u.id INTO v_edwin   FROM app_user u JOIN teacher t ON t.id = u.id
    WHERE u.email = 'edwin.mendoza@unicesar.edu.co';
    SELECT id INTO v_natalia FROM app_user WHERE email = 'natalia.fuentes@unicesar.edu.co';
    SELECT id INTO v_miguel  FROM app_user WHERE email = 'miguel.sarmiento@unicesar.edu.co';
    SELECT id INTO v_oscar   FROM app_user WHERE email = 'oscar.palomino@unicesar.edu.co';
    IF v_edwin IS NULL OR v_natalia IS NULL OR v_miguel IS NULL OR v_oscar IS NULL THEN
        RAISE EXCEPTION 'No están los usuarios de demostración.'
            USING HINT = 'Ejecute primero bd/02-seed-dev.sql sobre esta misma base.';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM moment WHERE id = 1) THEN
        RAISE EXCEPTION 'No existe el momento con id 1 (el Momento 1 de 2026-2 que crea el esquema).';
    END IF;
    RAISE NOTICE 'OK: los 3 procedimientos, los 4 disparadores y los datos de demostración están.';

    -- -------------------------------------------------------------------------
    RAISE NOTICE '==================================================================';
    RAISE NOTICE 'PASO 1 · Periodo de destino';
    -- -------------------------------------------------------------------------
    -- Se usa 2027-1; si ya tiene una copia del Momento 1 (por ejemplo, porque se
    -- ejecutó CALL sp_copiar_momento(1, '2027-1') a mano), se usa 2027-2.
    SELECT c.code INTO v_periodo
    FROM (VALUES (1, '2027-1'), (2, '2027-2')) AS c (orden, code)
    WHERE NOT EXISTS (
        SELECT 1 FROM moment m
        JOIN academic_period ap ON ap.id = m.period_id
        JOIN moment orig ON orig.id = 1
        WHERE ap.code = c.code AND m.program_id = orig.program_id AND m.number = orig.number)
    ORDER BY c.orden
    LIMIT 1;
    IF v_periodo IS NULL THEN
        RAISE EXCEPTION '2027-1 y 2027-2 ya tienen una copia del Momento 1: no hay periodo libre para la demo.';
    END IF;

    IF EXISTS (SELECT 1 FROM academic_period WHERE code = v_periodo) THEN
        RAISE NOTICE 'El periodo % ya existe: se usa tal cual.', v_periodo;
    ELSE
        INSERT INTO academic_period (code, start_date, end_date, upc_evaluation_deadline)
        SELECT v_periodo, s, s + 130, s + 123
        FROM (SELECT CASE v_periodo WHEN '2027-1' THEN DATE '2027-02-01'
                                    ELSE DATE '2027-08-02' END AS s) AS d;
        RAISE NOTICE 'Se creó el periodo %.', v_periodo;
    END IF;
    SELECT start_date, upc_evaluation_deadline INTO v_inicio, v_limite_upc
    FROM academic_period WHERE code = v_periodo;
    RAISE NOTICE 'Periodo %: empieza el %, límite de evaluación UPC el %.', v_periodo, v_inicio, v_limite_upc;

    -- -------------------------------------------------------------------------
    RAISE NOTICE '==================================================================';
    RAISE NOTICE 'PASO 2 · CALL sp_copiar_momento(1, ''%'')', v_periodo;
    -- -------------------------------------------------------------------------
    CALL sp_copiar_momento(1, v_periodo);

    SELECT m.id INTO v_momento
    FROM moment m
    JOIN academic_period ap ON ap.id = m.period_id AND ap.code = v_periodo
    JOIN moment orig ON orig.id = 1
    WHERE m.program_id = orig.program_id AND m.number = orig.number;

    -- -------------------------------------------------------------------------
    RAISE NOTICE '==================================================================';
    RAISE NOTICE 'PASO 3 · Copiar otra vez al mismo periodo';
    -- -------------------------------------------------------------------------
    BEGIN
        CALL sp_copiar_momento(1, v_periodo);
        RAISE NOTICE 'ERROR DE LA DEMO: la segunda copia no debió pasar.';
    EXCEPTION WHEN OTHERS THEN
        RAISE NOTICE 'RECHAZADO (esperado): %', SQLERRM;
    END;

    -- -------------------------------------------------------------------------
    RAISE NOTICE '==================================================================';
    RAISE NOTICE 'PASO 4 · Disparador trg_evaluator_weight_suma';
    -- -------------------------------------------------------------------------
    SELECT m.teacher_weight + COALESCE(sum(ew.weight), 0) INTO v_suma
    FROM moment m LEFT JOIN evaluator_weight ew ON ew.moment_id = m.id
    WHERE m.id = v_momento GROUP BY m.teacher_weight;
    RAISE NOTICE 'Pesos actuales del momento %: suman % %%.', v_momento, v_suma;

    -- El disparador revisa al confirmar (COMMIT) y esta demo termina en ROLLBACK:
    -- se pone en modo inmediato para ver el rechazo en el momento del cambio.
    SET CONSTRAINTS trg_evaluator_weight_suma, trg_moment_teacher_weight_suma IMMEDIATE;
    RAISE NOTICE 'SET CONSTRAINTS ... IMMEDIATE: la suma se revisa en cada cambio, no al confirmar.';

    BEGIN
        UPDATE evaluator_weight ew SET weight = 50
        FROM evaluator_type et
        WHERE ew.evaluator_type_id = et.id AND et.name = 'Empresario' AND ew.moment_id = v_momento;
        RAISE NOTICE 'ERROR DE LA DEMO: el peso de 50 %% no debió pasar.';
    EXCEPTION WHEN OTHERS THEN
        RAISE NOTICE 'Intento: subir el peso del Empresario de 25 a 50.';
        RAISE NOTICE 'RECHAZADO (esperado): %', SQLERRM;
    END;

    BEGIN
        UPDATE moment SET teacher_weight = 90 WHERE id = v_momento;
        RAISE NOTICE 'ERROR DE LA DEMO: el peso del docente de 90 %% no debió pasar.';
    EXCEPTION WHEN OTHERS THEN
        RAISE NOTICE 'Intento: subir el peso del docente de 60 a 90 (trg_moment_teacher_weight_suma).';
        RAISE NOTICE 'RECHAZADO (esperado): %', SQLERRM;
    END;

    SET CONSTRAINTS trg_evaluator_weight_suma, trg_moment_teacher_weight_suma DEFERRED;

    -- -------------------------------------------------------------------------
    RAISE NOTICE '==================================================================';
    RAISE NOTICE 'PASO 5 · CALL sp_lanzar_momento(%) sin fechas', v_momento;
    -- -------------------------------------------------------------------------
    BEGIN
        CALL sp_lanzar_momento(v_momento);
        RAISE NOTICE 'ERROR DE LA DEMO: no debió lanzarse sin fechas.';
    EXCEPTION WHEN OTHERS THEN
        RAISE NOTICE 'RECHAZADO (esperado): %', SQLERRM;
    END;

    -- -------------------------------------------------------------------------
    RAISE NOTICE '==================================================================';
    RAISE NOTICE 'PASO 6 · Fechas, grupo e integrantes';
    -- -------------------------------------------------------------------------
    -- Ventanas en orden, dentro del periodo y antes del límite de la UPC.
    UPDATE moment
    SET group_formation_start = v_inicio + 7,
        group_formation_end   = v_inicio + 25,
        submission_start      = v_inicio + 28,
        submission_end        = v_inicio + 95,
        grading_start         = v_inicio + 98,
        grading_end           = LEAST(v_inicio + 116, v_limite_upc)
    WHERE id = v_momento;
    RAISE NOTICE 'Ventanas: grupos % a %, entregas % a %, calificación % a %.',
        v_inicio + 7, v_inicio + 25, v_inicio + 28, v_inicio + 95,
        v_inicio + 98, LEAST(v_inicio + 116, v_limite_upc);

    INSERT INTO project_group (moment_id, teacher_id, name, project_title)
    VALUES (v_momento, v_edwin, 'Grupo Demo', 'Demostración de procedimientos y disparadores')
    RETURNING id INTO v_grupo;
    RAISE NOTICE 'El docente Edwin Mendoza habilita "Grupo Demo" (id %).', v_grupo;

    CALL sp_agregar_integrante(v_grupo, v_natalia);
    CALL sp_agregar_integrante(v_grupo, v_miguel);

    BEGIN
        CALL sp_agregar_integrante(v_grupo, v_natalia);
        RAISE NOTICE 'ERROR DE LA DEMO: Natalia no debió quedar dos veces.';
    EXCEPTION WHEN OTHERS THEN
        RAISE NOTICE 'Intento: agregar otra vez a Natalia.';
        RAISE NOTICE 'RECHAZADO (esperado): %', SQLERRM;
    END;

    -- -------------------------------------------------------------------------
    RAISE NOTICE '==================================================================';
    RAISE NOTICE 'PASO 7 · Lanzar el momento';
    -- -------------------------------------------------------------------------
    BEGIN
        CALL sp_lanzar_momento(v_momento);
        RAISE NOTICE 'ERROR DE LA DEMO: no debió lanzarse con un grupo incompleto sin confirmar.';
    EXCEPTION WHEN OTHERS THEN
        RAISE NOTICE 'Intento: lanzar con "Grupo Demo" de 2 integrantes (mínimo 3).';
        RAISE NOTICE 'RECHAZADO (esperado): %', SQLERRM;
    END;

    CALL sp_agregar_integrante(v_grupo, v_oscar);
    CALL sp_lanzar_momento(v_momento);

    -- -------------------------------------------------------------------------
    RAISE NOTICE '==================================================================';
    RAISE NOTICE 'PASO 8 · Evaluación: trg_criterion_grade_validar y trg_evaluation_bitacora';
    -- -------------------------------------------------------------------------
    INSERT INTO evaluation (project_group_id, evaluator_id, status, evaluated_at)
    VALUES (v_grupo, v_edwin, 'DRAFT', CURRENT_TIMESTAMP)
    RETURNING id INTO v_eval;
    RAISE NOTICE 'Edwin abre su evaluación del grupo (id %, en DRAFT).', v_eval;

    -- Criterio "Identificación del problema" (RAP1) del momento nuevo y su nivel Alto.
    SELECT c.id, pl.id, pl.score INTO v_crit, v_nivel, v_puntaje
    FROM evaluation_criterion c
    JOIN learning_outcome lo ON lo.id = c.learning_outcome_id
    JOIN performance_level pl ON pl.criterion_id = c.id AND pl.name = 'Alto'
    WHERE lo.moment_id = v_momento AND lo.code = 'RAP1' AND c.display_order = 1;

    -- Un nivel de otro criterio del mismo momento (RAP3).
    SELECT pl.id INTO v_nivel_otro
    FROM evaluation_criterion c
    JOIN learning_outcome lo ON lo.id = c.learning_outcome_id
    JOIN performance_level pl ON pl.criterion_id = c.id AND pl.name = 'Alto'
    WHERE lo.moment_id = v_momento AND lo.code = 'RAP3' AND c.display_order = 1;

    -- El mismo criterio, pero de la rúbrica del momento original (2026-2).
    SELECT c.id, pl.id, pl.score INTO v_crit_viejo, v_nivel_viejo, v_puntaje_v
    FROM evaluation_criterion c
    JOIN learning_outcome lo ON lo.id = c.learning_outcome_id
    JOIN performance_level pl ON pl.criterion_id = c.id AND pl.name = 'Alto'
    WHERE lo.moment_id = 1 AND lo.code = 'RAP1' AND c.display_order = 1;

    BEGIN
        INSERT INTO criterion_grade (evaluation_id, criterion_id, performance_level_id, score)
        VALUES (v_eval, v_crit, v_nivel_otro, v_puntaje);
        RAISE NOTICE 'ERROR DE LA DEMO: el nivel de otro criterio no debió pasar.';
    EXCEPTION WHEN OTHERS THEN
        RAISE NOTICE 'Intento a) calificar RAP1 con un nivel que es del RAP3.';
        RAISE NOTICE 'RECHAZADO (esperado): %', SQLERRM;
    END;

    BEGIN
        INSERT INTO criterion_grade (evaluation_id, criterion_id, performance_level_id, score)
        VALUES (v_eval, v_crit_viejo, v_nivel_viejo, v_puntaje_v);
        RAISE NOTICE 'ERROR DE LA DEMO: el criterio de otro momento no debió pasar.';
    EXCEPTION WHEN OTHERS THEN
        RAISE NOTICE 'Intento b) usar el criterio de la rúbrica de 2026-2.';
        RAISE NOTICE 'RECHAZADO (esperado): %', SQLERRM;
    END;

    BEGIN
        INSERT INTO criterion_grade (evaluation_id, criterion_id, performance_level_id, score)
        VALUES (v_eval, v_crit, v_nivel, 0.60);
        RAISE NOTICE 'ERROR DE LA DEMO: el puntaje inflado no debió pasar.';
    EXCEPTION WHEN OTHERS THEN
        RAISE NOTICE 'Intento c) nivel Alto con puntaje 0.60 en vez de %.', v_puntaje;
        RAISE NOTICE 'RECHAZADO (esperado): %', SQLERRM;
    END;

    INSERT INTO criterion_grade (evaluation_id, criterion_id, performance_level_id, score)
    VALUES (v_eval, v_crit, v_nivel, v_puntaje);
    RAISE NOTICE 'ACEPTADO: RAP1 · Identificación del problema = Alto (%).', v_puntaje;

    UPDATE evaluation SET status = 'SUBMITTED', evaluated_at = CURRENT_TIMESTAMP WHERE id = v_eval;
    RAISE NOTICE 'Edwin envía la evaluación (SUBMITTED).';

    RAISE NOTICE 'Bitácora evaluation_log de la evaluación %:', v_eval;
    FOR v_fila IN
        SELECT operation, coalesce(old_status, '-') AS antes, coalesce(new_status, '-') AS despues,
               db_user, to_char(changed_at, 'YYYY-MM-DD HH24:MI:SS') AS cuando
        FROM evaluation_log WHERE evaluation_id = v_eval ORDER BY id
    LOOP
        RAISE NOTICE '   % · % -> % · por % · %',
            rpad(v_fila.operation, 6), v_fila.antes, v_fila.despues, v_fila.db_user, v_fila.cuando;
    END LOOP;

    -- -------------------------------------------------------------------------
    RAISE NOTICE '==================================================================';
    RAISE NOTICE 'FIN · Momento % (%) lanzado, "Grupo Demo" con 3 integrantes y una evaluación enviada.',
        v_momento, v_periodo;
    RAISE NOTICE 'Todo se deshace con el ROLLBACK de la última línea: la base queda como estaba.';
END;
$demo$;

ROLLBACK;
