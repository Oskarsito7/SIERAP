-- =============================================================================
-- SIERAP · 08-demostracion.sql — Guion de la sustentación
-- =============================================================================
-- Muestra cada procedimiento funcionando y fallando, y cada disparador actuando.
-- Los fallos esperados van dentro de bloques DO con EXCEPTION: el error se
-- muestra como NOTICE y el guion sigue hasta el final.
--
-- Requiere, sobre la misma base: 01-schema.sql + V12..V14, 02-seed-dev.sql,
-- 05-procedimientos.sql y 06-disparadores.sql.
--
-- Funciona igual en pgAdmin y en psql (no usa comandos de psql como \gset).
--
-- SE PUEDE REPETIR: todo corre dentro de BEGIN ... ROLLBACK, así que la base
-- queda como estaba. Para conservar los cambios, cambiar el ROLLBACK final por
-- COMMIT.
--
-- Cómo correrlo en pgAdmin:
--   * Todo de una vez: F5. Los mensajes salen en la pestaña Messages; la pestaña
--     Data Output solo muestra el resultado del último SELECT.
--   * Por partes (recomendado para exponer): seleccionar con el mouse desde
--     BEGIN hasta el final de P1 y pulsar F5; luego seleccionar P2 y F5, etc.
--     Así cada SELECT muestra su tabla. Al terminar, seleccionar ROLLBACK y F5.
-- =============================================================================

BEGIN;

-- ------------------------------------------------------------- Preparación --
-- Si 2027-1 ya tiene una copia guardada del Momento 1, la copia de P1 no puede
-- "funcionar": se avisa de una vez en lugar de fallar a mitad de la exposición.
DO $$ BEGIN
    IF EXISTS (SELECT 1 FROM moment m
               JOIN academic_period ap ON ap.id = m.period_id AND ap.code = '2027-1'
               JOIN moment orig ON orig.id = 1
               WHERE m.program_id = orig.program_id AND m.number = orig.number) THEN
        RAISE EXCEPTION 'El periodo 2027-1 ya tiene una copia del Momento 1 guardada en esta base.'
            USING HINT = 'Use una base recién preparada (sierap_demo) o cambie 2027-1 por otro periodo en este guion.';
    END IF;
    RAISE NOTICE 'Preparación: base "%" lista para la demostración.', current_database();
END $$;

-- Periodo destino para copiar la configuración (si ya existe, se usa tal cual).
INSERT INTO academic_period (code, start_date, end_date, upc_evaluation_deadline)
VALUES ('2027-1', DATE '2027-02-01', DATE '2027-06-30', DATE '2027-06-15')
ON CONFLICT (code) DO NOTHING;

-- ---------------------------------------------------------------- P1 -------
-- sp_copiar_momento
-- Falla: el periodo no existe.
DO $$ BEGIN
    CALL sp_copiar_momento(1, '2030-9');
EXCEPTION WHEN OTHERS THEN RAISE NOTICE 'P1 rechazado: %', SQLERRM; END $$;

-- Funciona: copia el Momento 1 de 2026-2 al periodo 2027-1.
CALL sp_copiar_momento(1, '2027-1');

-- Falla: ya existe un Momento 1 del programa en 2027-1.
DO $$ BEGIN
    CALL sp_copiar_momento(1, '2027-1');
EXCEPTION WHEN OTHERS THEN RAISE NOTICE 'P1 rechazado: %', SQLERRM; END $$;

SELECT m.id, ap.code AS periodo, m.status,
       (SELECT COUNT(*) FROM learning_outcome lo WHERE lo.moment_id = m.id) AS rap,
       (SELECT COUNT(*) FROM evaluation_criterion ec JOIN learning_outcome lo
               ON lo.id = ec.learning_outcome_id WHERE lo.moment_id = m.id) AS criterios,
       (SELECT COUNT(*) FROM performance_level pl JOIN evaluation_criterion ec ON ec.id = pl.criterion_id
               JOIN learning_outcome lo ON lo.id = ec.learning_outcome_id
         WHERE lo.moment_id = m.id) AS niveles
FROM moment m JOIN academic_period ap ON ap.id = m.period_id
WHERE ap.code = '2027-1';

-- ---------------------------------------------------------------- P2 -------
-- sp_lanzar_momento
-- Falla: el momento copiado no tiene fechas.
DO $$ DECLARE v_id BIGINT; BEGIN
    SELECT m.id INTO v_id FROM moment m JOIN academic_period ap
    ON ap.id = m.period_id WHERE ap.code = '2027-1';
    CALL sp_lanzar_momento(v_id);
EXCEPTION WHEN OTHERS THEN RAISE NOTICE 'P2 rechazado: %', SQLERRM; END $$;

-- Falla: el Momento 2 de 2026-2 tiene RAP sin criterios. Se le ponen fechas
-- válidas para que el rechazo sea por los criterios; al fallar, el bloque
-- deshace también esas fechas.
DO $$ DECLARE v_id BIGINT; BEGIN
    SELECT m.id INTO v_id FROM moment m JOIN academic_period ap
    ON ap.id = m.period_id WHERE ap.code = '2026-2' AND m.number = 2;
    UPDATE moment SET group_formation_start = '2026-11-02', group_formation_end = '2026-11-06',
                      submission_start = '2026-11-09', submission_end = '2026-11-20',
                      grading_start = '2026-11-23', grading_end = '2026-11-27'
    WHERE id = v_id;
    CALL sp_lanzar_momento(v_id);
EXCEPTION WHEN OTHERS THEN RAISE NOTICE 'P2 rechazado: %', SQLERRM; END $$;

-- Funciona: se ponen las fechas del momento copiado y se lanza. La calificación
-- termina el 2027-06-11 o antes, si el límite UPC del periodo es más temprano.
DO $$ DECLARE v_id BIGINT; BEGIN
    UPDATE moment m SET group_formation_start = '2027-02-15', group_formation_end = '2027-02-26',
                        submission_start = '2027-03-01', submission_end = '2027-05-14',
                        grading_start = '2027-05-17',
                        grading_end = LEAST(DATE '2027-06-11', ap.upc_evaluation_deadline)
    FROM academic_period ap WHERE ap.id = m.period_id AND ap.code = '2027-1'
    RETURNING m.id INTO v_id;
    CALL sp_lanzar_momento(v_id);
END $$;

-- ---------------------------------------------------------------- P3 -------
-- sp_agregar_integrante
-- Preparación: los docentes Edwin y Claudia habilitan un grupo cada uno en el
-- momento copiado (2027-1), que tiene la calificación abierta.
INSERT INTO project_group (moment_id, teacher_id, name, project_title)
SELECT m.id, u.id, v.nombre, v.titulo
FROM (VALUES ('edwin.mendoza@unicesar.edu.co', 'Grupo E', 'Demostración: grupo de Edwin'),
             ('claudia.onate@unicesar.edu.co', 'Grupo F', 'Demostración: grupo de Claudia'))
     AS v (correo, nombre, titulo)
JOIN app_user u ON u.email = v.correo
JOIN moment m ON m.number = 1
JOIN academic_period ap ON ap.id = m.period_id AND ap.code = '2027-1';

-- Falla: el estudiante no existe.
DO $$ DECLARE v_grupo BIGINT; BEGIN
    SELECT g.id INTO v_grupo FROM project_group g JOIN moment m ON m.id = g.moment_id
    JOIN academic_period ap ON ap.id = m.period_id AND ap.code = '2027-1' WHERE g.name = 'Grupo E';
    CALL sp_agregar_integrante(v_grupo, 99999);
EXCEPTION WHEN OTHERS THEN RAISE NOTICE 'P3 rechazado: %', SQLERRM; END $$;

-- Falla: el Grupo D es del Momento 1 de 2026-2, cuya calificación ya cerró
-- (2026-11-20): después de esa fecha no se agregan estudiantes.
DO $$ DECLARE v_grupo BIGINT; v_est BIGINT; BEGIN
    SELECT g.id INTO v_grupo FROM project_group g JOIN moment m ON m.id = g.moment_id
    JOIN academic_period ap ON ap.id = m.period_id AND ap.code = '2026-2' WHERE g.name = 'Grupo D';
    SELECT id INTO v_est FROM app_user WHERE email = 'natalia.fuentes@unicesar.edu.co';
    CALL sp_agregar_integrante(v_grupo, v_est);
EXCEPTION WHEN OTHERS THEN RAISE NOTICE 'P3 rechazado: %', SQLERRM; END $$;

-- Funciona: Natalia y Oscar entran al Grupo E.
DO $$ DECLARE v_grupo BIGINT; v_est RECORD; BEGIN
    SELECT g.id INTO v_grupo FROM project_group g JOIN moment m ON m.id = g.moment_id
    JOIN academic_period ap ON ap.id = m.period_id AND ap.code = '2027-1' WHERE g.name = 'Grupo E';
    FOR v_est IN SELECT id FROM app_user
                 WHERE email IN ('natalia.fuentes@unicesar.edu.co', 'oscar.palomino@unicesar.edu.co')
                 ORDER BY email DESC
    LOOP
        CALL sp_agregar_integrante(v_grupo, v_est.id);
    END LOOP;
END $$;

-- Falla: Oscar ya está en el Grupo E y no puede entrar también al Grupo F del
-- mismo momento (un grupo por momento).
DO $$ DECLARE v_grupo BIGINT; v_est BIGINT; BEGIN
    SELECT g.id INTO v_grupo FROM project_group g JOIN moment m ON m.id = g.moment_id
    JOIN academic_period ap ON ap.id = m.period_id AND ap.code = '2027-1' WHERE g.name = 'Grupo F';
    SELECT id INTO v_est FROM app_user WHERE email = 'oscar.palomino@unicesar.edu.co';
    CALL sp_agregar_integrante(v_grupo, v_est);
EXCEPTION WHEN OTHERS THEN RAISE NOTICE 'P3 rechazado: %', SQLERRM; END $$;

SELECT g.name AS grupo, u.first_names || ' ' || u.last_names AS integrante
FROM project_group g
JOIN moment m ON m.id = g.moment_id
JOIN academic_period ap ON ap.id = m.period_id AND ap.code = '2027-1'
JOIN project_group_member pgm ON pgm.project_group_id = g.id
JOIN app_user u ON u.id = pgm.student_id
ORDER BY g.name, u.last_names;

-- ---------------------------------------------------------------- D1 -------
-- trg_criterion_grade_validar
-- Rechazo: en una evaluación ya enviada (Grupo A), cambiar a mano el puntaje de
-- una nota "Alto" (0.48) a 0.60. El puntaje siempre debe ser el del nivel.
DO $$ BEGIN
    UPDATE criterion_grade SET score = 0.60
    WHERE id = (SELECT cg.id FROM criterion_grade cg
                JOIN evaluation e ON e.id = cg.evaluation_id AND e.status = 'SUBMITTED'
                JOIN project_group g ON g.id = e.project_group_id AND g.name = 'Grupo A'
                JOIN performance_level pl ON pl.id = cg.performance_level_id
                WHERE pl.score <> 0.60
                ORDER BY cg.id LIMIT 1);
    RAISE NOTICE 'D1: ERROR DEL GUION, el cambio de puntaje no debió pasar.';
EXCEPTION WHEN OTHERS THEN RAISE NOTICE 'D1 rechazó: %', SQLERRM; END $$;

-- Rechazo: en el borrador del empresario (Grupo B), elegir un nivel de OTRO criterio.
DO $$ BEGIN
    UPDATE criterion_grade cg
    SET performance_level_id = (SELECT pl.id FROM performance_level pl
                                WHERE pl.criterion_id <> cg.criterion_id ORDER BY pl.id LIMIT 1)
    WHERE cg.evaluation_id = (SELECT e.id FROM evaluation e WHERE e.status = 'DRAFT' ORDER BY e.id LIMIT 1);
    RAISE NOTICE 'D1: ERROR DEL GUION, el nivel de otro criterio no debió pasar.';
EXCEPTION WHEN OTHERS THEN RAISE NOTICE 'D1 rechazó: %', SQLERRM; END $$;

-- ---------------------------------------------------------------- D2 -------
-- trg_evaluation_bitacora
-- El empresario envía su borrador del Grupo B: el disparador escribe en la
-- bitácora de evaluaciones (tabla evaluation_log).
UPDATE evaluation SET status = 'SUBMITTED' WHERE status = 'DRAFT';

DO $$ DECLARE v RECORD; BEGIN
    FOR v IN SELECT l.operation, l.old_status, l.new_status, g.name AS grupo,
                    u.first_names || ' ' || u.last_names AS evaluador
             FROM evaluation_log l
             JOIN project_group g ON g.id = l.project_group_id
             JOIN app_user u ON u.id = l.evaluator_id
             ORDER BY l.id DESC LIMIT 1
    LOOP
        RAISE NOTICE 'D2 bitácora: % de % (%): % -> %',
            v.operation, v.evaluador, v.grupo, v.old_status, v.new_status;
    END LOOP;
END $$;

SELECT l.id, l.changed_at, l.operation, l.old_status, l.new_status,
       g.name AS grupo, u.first_names || ' ' || u.last_names AS evaluador, l.db_user
FROM evaluation_log l
JOIN project_group g ON g.id = l.project_group_id
JOIN app_user u ON u.id = l.evaluator_id
ORDER BY l.id DESC LIMIT 3;

-- Bitácora de auditoría (V13): sp_lanzar_momento dejó constancia del
-- lanzamiento de P2...
SELECT id, action, entity_id, actor_name, summary FROM audit_log ORDER BY id DESC LIMIT 3;

-- ...y esa bitácora es inmutable (disparador trg_audit_log_immutable de V13).
DO $$ BEGIN
    DELETE FROM audit_log;
    RAISE NOTICE 'V13: ERROR DEL GUION, el borrado no debió pasar.';
EXCEPTION WHEN OTHERS THEN RAISE NOTICE 'V13 rechazó: %', SQLERRM; END $$;

-- ----------------------------------------------------------------- Fin -----
-- Deshace todo lo anterior: el guion se puede volver a correr. Cambiar por
-- COMMIT para conservar los cambios.
ROLLBACK;
