-- =============================================================================
-- SIERAP · 05-procedimientos.sql — Procedimientos almacenados
-- =============================================================================
-- Requisito: esquema completo (01-schema.sql + V12, V13 y V14) y, para probarlos
-- con datos, 02-seed-dev.sql.
--
-- Se puede ejecutar varias veces: CREATE OR REPLACE solo reemplaza el código de
-- cada procedimiento, nunca toca los datos.
--
-- Los tres repiten en la base de datos las reglas que el backend aplica en
-- MomentServiceImpl.copy / Moment.launch() / GroupServiceImpl.addMember, para
-- poder ejecutar esas operaciones desde pgAdmin con las mismas validaciones.
-- Cada uno informa con RAISE NOTICE lo que hizo (pestaña Messages de pgAdmin) y,
-- si una regla no se cumple, aborta con RAISE EXCEPTION sin dejar cambios.
--
--   sp_copiar_momento(momento, periodo)   copia la configuración de un momento
--   sp_lanzar_momento(momento[, confirmar]) valida y lanza un momento
--   sp_agregar_integrante(grupo, estudiante) agrega un estudiante a un grupo
-- =============================================================================


-- -----------------------------------------------------------------------------
-- sp_copiar_momento
-- -----------------------------------------------------------------------------
-- Copia la configuración de un momento a otro periodo académico (ADR-010: la
-- configuración se versiona por periodo). El momento nuevo queda en
-- CONFIGURATION y sin ventanas de fechas, con:
--   * el peso del docente y los pesos por tipo de evaluador,
--   * los RAP, sus criterios y los niveles de desempeño de cada criterio.
-- No copia grupos, entregas ni notas: esos son del periodo de origen.
--
-- Ejemplo:  CALL sp_copiar_momento(1, '2027-1');
-- -----------------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE sp_copiar_momento(
    p_momento_id      BIGINT,
    p_periodo_destino VARCHAR
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_origen        moment%ROWTYPE;
    v_periodo_orig  academic_period.code%TYPE;
    v_periodo_dest  academic_period%ROWTYPE;
    v_programa      program.name%TYPE;
    v_nuevo_id      BIGINT;
    v_rap           RECORD;
    v_criterio      RECORD;
    v_nuevo_rap     BIGINT;
    v_nuevo_crit    BIGINT;
    v_total_rap     INTEGER := 0;
    v_total_crit    INTEGER := 0;
    v_total_niv     INTEGER := 0;
    v_total_pesos   INTEGER := 0;
    v_filas         INTEGER;
BEGIN
    SELECT * INTO v_origen FROM moment WHERE id = p_momento_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'No existe el momento con id %.', p_momento_id
            USING HINT = 'Consulte los momentos con: SELECT id, number, name, period_id FROM moment;';
    END IF;

    SELECT code INTO v_periodo_orig FROM academic_period WHERE id = v_origen.period_id;
    SELECT name INTO v_programa FROM program WHERE id = v_origen.program_id;

    SELECT * INTO v_periodo_dest FROM academic_period WHERE code = p_periodo_destino;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'No existe el periodo académico %.', p_periodo_destino
            USING HINT = 'Créelo primero con sus fechas reales: INSERT INTO academic_period '
                      || '(code, start_date, end_date, upc_evaluation_deadline) VALUES ('''
                      || p_periodo_destino || ''', DATE ''AAAA-MM-DD'', DATE ''AAAA-MM-DD'', DATE ''AAAA-MM-DD'');';
    END IF;

    IF v_periodo_dest.id = v_origen.period_id THEN
        RAISE EXCEPTION 'El periodo de origen y el de destino no pueden ser el mismo (%).', p_periodo_destino;
    END IF;

    IF EXISTS (SELECT 1 FROM moment
               WHERE program_id = v_origen.program_id
                 AND period_id = v_periodo_dest.id
                 AND number = v_origen.number) THEN
        RAISE EXCEPTION 'Ya existe el Momento % de % en el periodo %: no se copió nada.',
            v_origen.number, v_programa, p_periodo_destino;
    END IF;

    RAISE NOTICE '[sp_copiar_momento] Copiando "%" de % (%) al periodo %...',
        v_origen.name, v_programa, v_periodo_orig, p_periodo_destino;

    -- El momento nuevo: mismos datos académicos, sin fechas y en configuración.
    INSERT INTO moment (program_id, period_id, number, name, subject,
                        semester_from, semester_to, requirement_level,
                        min_members, max_members, status, teacher_weight)
    VALUES (v_origen.program_id, v_periodo_dest.id, v_origen.number, v_origen.name,
            v_origen.subject, v_origen.semester_from, v_origen.semester_to,
            v_origen.requirement_level, v_origen.min_members, v_origen.max_members,
            'CONFIGURATION', v_origen.teacher_weight)
    RETURNING id INTO v_nuevo_id;

    -- Pesos por tipo de evaluador (el del docente ya viene en teacher_weight).
    INSERT INTO evaluator_weight (moment_id, evaluator_type_id, weight)
    SELECT v_nuevo_id, evaluator_type_id, weight
    FROM evaluator_weight
    WHERE moment_id = v_origen.id;
    GET DIAGNOSTICS v_total_pesos = ROW_COUNT;

    -- RAP → criterios → niveles, en el mismo orden del original.
    FOR v_rap IN
        SELECT id, code, description FROM learning_outcome
        WHERE moment_id = v_origen.id ORDER BY code
    LOOP
        INSERT INTO learning_outcome (moment_id, code, description)
        VALUES (v_nuevo_id, v_rap.code, v_rap.description)
        RETURNING id INTO v_nuevo_rap;
        v_total_rap := v_total_rap + 1;

        FOR v_criterio IN
            SELECT id, description, display_order FROM evaluation_criterion
            WHERE learning_outcome_id = v_rap.id ORDER BY display_order, id
        LOOP
            INSERT INTO evaluation_criterion (learning_outcome_id, description, display_order)
            VALUES (v_nuevo_rap, v_criterio.description, v_criterio.display_order)
            RETURNING id INTO v_nuevo_crit;
            v_total_crit := v_total_crit + 1;

            INSERT INTO performance_level (criterion_id, name, description, score, display_order)
            SELECT v_nuevo_crit, name, description, score, display_order
            FROM performance_level
            WHERE criterion_id = v_criterio.id
            ORDER BY display_order, id;
            GET DIAGNOSTICS v_filas = ROW_COUNT;
            v_total_niv := v_total_niv + v_filas;
        END LOOP;
    END LOOP;

    RAISE NOTICE '[sp_copiar_momento] Momento nuevo id % en % (estado CONFIGURATION, sin fechas).',
        v_nuevo_id, p_periodo_destino;
    RAISE NOTICE '[sp_copiar_momento] Copiados: % RAP, % criterios, % niveles; docente al % %% y % peso(s) de evaluador externo.',
        v_total_rap, v_total_crit, v_total_niv, v_origen.teacher_weight, v_total_pesos;
END;
$$;

COMMENT ON PROCEDURE sp_copiar_momento(BIGINT, VARCHAR) IS
    'Copia la configuración de un momento (pesos, RAP, criterios y niveles) a otro periodo, en CONFIGURATION y sin fechas.';


-- -----------------------------------------------------------------------------
-- sp_lanzar_momento
-- -----------------------------------------------------------------------------
-- Lanza un momento (ADR-012): pasa de CONFIGURATION a LAUNCHED si cumple todo lo
-- que exige Moment.launch():
--   * las tres ventanas de fechas definidas, en orden y sin solaparse,
--   * la calificación termina a más tardar en el límite de la UPC del periodo,
--   * al menos un RAP, cada RAP con criterios y cada criterio con niveles,
--   * peso del docente + pesos de los evaluadores = 100 %.
-- Si hay grupos con menos integrantes que el mínimo, exige confirmarlo con el
-- segundo parámetro, igual que la pantalla del admin. Deja constancia en la
-- bitácora de auditoría (audit_log, acción MOMENT_LAUNCHED).
--
-- Ejemplos:  CALL sp_lanzar_momento(5);
--            CALL sp_lanzar_momento(5, TRUE);   -- lanzar aunque haya grupos incompletos
-- -----------------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE sp_lanzar_momento(
    p_momento_id          BIGINT,
    p_confirmar_bajo_min  BOOLEAN DEFAULT FALSE
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_m            moment%ROWTYPE;
    v_periodo      academic_period%ROWTYPE;
    v_programa     program%ROWTYPE;
    v_peso_total   NUMERIC(7, 2);
    v_rap          RECORD;
    v_criterio     RECORD;
    v_total_rap    INTEGER;
    v_grupos       INTEGER;
    v_incompletos  TEXT;
    v_n_incomp     INTEGER;
BEGIN
    -- FOR UPDATE: dos lanzamientos simultáneos del mismo momento quedan en fila.
    SELECT * INTO v_m FROM moment WHERE id = p_momento_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'No existe el momento con id %.', p_momento_id;
    END IF;
    SELECT * INTO v_periodo FROM academic_period WHERE id = v_m.period_id;
    SELECT * INTO v_programa FROM program WHERE id = v_m.program_id;

    RAISE NOTICE '[sp_lanzar_momento] Validando "%" de % (%)...',
        v_m.name, v_programa.name, v_periodo.code;

    IF v_m.status = 'LAUNCHED' THEN
        RAISE EXCEPTION 'El momento ya fue lanzado: su configuración no se puede modificar.';
    END IF;

    IF v_m.group_formation_start IS NULL OR v_m.group_formation_end IS NULL
       OR v_m.submission_start IS NULL OR v_m.submission_end IS NULL
       OR v_m.grading_start IS NULL OR v_m.grading_end IS NULL THEN
        RAISE EXCEPTION 'Para lanzar el momento se deben definir las tres ventanas de fechas.';
    END IF;

    -- Orden de las ventanas (los CHECK de la V5 ya lo garantizan; se repite aquí
    -- para dar el mismo mensaje que la API).
    IF v_m.group_formation_end >= v_m.submission_start THEN
        RAISE EXCEPTION 'La ventana de entregas debe empezar después de la de conformación de grupos.';
    END IF;
    IF v_m.submission_end >= v_m.grading_start THEN
        RAISE EXCEPTION 'La ventana de calificación debe empezar después de la de entregas.';
    END IF;
    IF v_m.grading_end > v_periodo.upc_evaluation_deadline THEN
        RAISE EXCEPTION 'La ventana de calificación debe terminar a más tardar el %, límite de evaluación de la UPC.',
            v_periodo.upc_evaluation_deadline;
    END IF;

    SELECT count(*) INTO v_total_rap FROM learning_outcome WHERE moment_id = v_m.id;
    IF v_total_rap = 0 THEN
        RAISE EXCEPTION 'El momento debe tener al menos un RAP.';
    END IF;
    FOR v_rap IN SELECT id, code FROM learning_outcome WHERE moment_id = v_m.id ORDER BY code LOOP
        IF NOT EXISTS (SELECT 1 FROM evaluation_criterion WHERE learning_outcome_id = v_rap.id) THEN
            RAISE EXCEPTION 'El % debe tener al menos un criterio.', v_rap.code;
        END IF;
        FOR v_criterio IN
            SELECT c.id, c.description FROM evaluation_criterion c
            WHERE c.learning_outcome_id = v_rap.id
              AND NOT EXISTS (SELECT 1 FROM performance_level pl WHERE pl.criterion_id = c.id)
        LOOP
            RAISE EXCEPTION 'El criterio "%" del % debe tener niveles de desempeño.',
                v_criterio.description, v_rap.code;
        END LOOP;
    END LOOP;

    SELECT v_m.teacher_weight + COALESCE(sum(weight), 0) INTO v_peso_total
    FROM evaluator_weight WHERE moment_id = v_m.id;
    IF v_peso_total <> 100 THEN
        RAISE EXCEPTION 'Los pesos de los evaluadores deben sumar 100 %% (hoy suman %).', v_peso_total;
    END IF;

    SELECT count(*) INTO v_grupos FROM project_group WHERE moment_id = v_m.id;
    SELECT string_agg(g.name, ', ' ORDER BY g.name), count(*)
    INTO v_incompletos, v_n_incomp
    FROM project_group g
    LEFT JOIN (SELECT project_group_id, count(*) AS total
               FROM project_group_member GROUP BY project_group_id) n
           ON n.project_group_id = g.id
    WHERE g.moment_id = v_m.id
      AND coalesce(n.total, 0) < v_m.min_members;

    IF v_incompletos IS NOT NULL AND NOT coalesce(p_confirmar_bajo_min, FALSE) THEN
        -- Mismo texto que MomentServiceImpl.launch.
        RAISE EXCEPTION 'Hay % por debajo del mínimo de % integrantes (%). Confirme para lanzar de todos modos.',
            CASE WHEN v_n_incomp = 1 THEN '1 grupo' ELSE v_n_incomp || ' grupos' END,
            v_m.min_members, v_incompletos
            USING HINT = 'CALL sp_lanzar_momento(' || v_m.id || ', TRUE);';
    END IF;

    UPDATE moment SET status = 'LAUNCHED' WHERE id = v_m.id;

    INSERT INTO audit_log (created_at, actor_id, actor_name, action, entity_type, entity_id,
                           faculty_id, summary, ip)
    VALUES (CURRENT_TIMESTAMP, NULL, 'pgAdmin (' || current_user || ')', 'MOMENT_LAUNCHED',
            'Moment', v_m.id, v_programa.faculty_id,
            'Lanzó el ' || v_m.name || ' de ' || v_programa.name || ' (' || v_periodo.code || ') con '
                || v_grupos || CASE WHEN v_grupos = 1 THEN ' grupo.' ELSE ' grupos.' END,
            NULL);

    IF v_incompletos IS NOT NULL THEN
        RAISE NOTICE '[sp_lanzar_momento] Lanzado con confirmación: grupos bajo el mínimo: %.', v_incompletos;
    END IF;
    RAISE NOTICE '[sp_lanzar_momento] Momento id % LANZADO: % RAP, pesos = 100 %%, % grupo(s). Calificación del % al %.',
        v_m.id, v_total_rap, v_grupos, v_m.grading_start, v_m.grading_end;
END;
$$;

COMMENT ON PROCEDURE sp_lanzar_momento(BIGINT, BOOLEAN) IS
    'Valida la configuración de un momento y lo pasa a LAUNCHED (mismas reglas que Moment.launch()).';


-- -----------------------------------------------------------------------------
-- sp_agregar_integrante
-- -----------------------------------------------------------------------------
-- Agrega un estudiante a un grupo, como lo hace el docente desde su pantalla:
--   * el grupo y el estudiante existen y la cuenta del estudiante está activa,
--   * la calificación del momento no ha cerrado (fecha de hoy, CURRENT_DATE),
--   * el estudiante es del programa del momento,
--   * no tiene ya grupo en ese mismo momento (un grupo por momento),
--   * el grupo no supera el máximo de integrantes del momento.
--
-- Ejemplo:  CALL sp_agregar_integrante(3, 20);   -- (id del grupo, id del estudiante)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE sp_agregar_integrante(
    p_grupo_id      BIGINT,
    p_estudiante_id BIGINT
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_grupo       project_group%ROWTYPE;
    v_m           moment%ROWTYPE;
    v_est         student%ROWTYPE;
    v_nombre      TEXT;
    v_activo      BOOLEAN;
    v_actual      project_group.name%TYPE;
    v_integrantes INTEGER;
BEGIN
    -- Mismo orden de bloqueo que el backend: primero el grupo, luego el estudiante.
    SELECT * INTO v_grupo FROM project_group WHERE id = p_grupo_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'No existe el grupo con id %.', p_grupo_id;
    END IF;

    SELECT * INTO v_est FROM student WHERE id = p_estudiante_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'No existe un estudiante con id %.', p_estudiante_id;
    END IF;
    SELECT first_names || ' ' || last_names, active INTO v_nombre, v_activo
    FROM app_user WHERE id = p_estudiante_id;

    SELECT * INTO v_m FROM moment WHERE id = v_grupo.moment_id;

    IF NOT v_activo THEN
        RAISE EXCEPTION 'La cuenta de % está desactivada.', v_nombre;
    END IF;
    IF v_m.grading_end IS NOT NULL AND CURRENT_DATE > v_m.grading_end THEN
        RAISE EXCEPTION 'La calificación del momento cerró el %: ya no se pueden agregar estudiantes.',
            v_m.grading_end;
    END IF;
    IF v_est.program_id <> v_m.program_id THEN
        RAISE EXCEPTION 'El estudiante % no es del programa del momento.', v_nombre;
    END IF;

    SELECT g.name INTO v_actual
    FROM project_group g
    JOIN project_group_member pgm ON pgm.project_group_id = g.id
    WHERE g.moment_id = v_m.id AND pgm.student_id = p_estudiante_id;
    IF FOUND THEN
        RAISE EXCEPTION 'El estudiante % ya tiene grupo en este momento: %.', v_nombre, v_actual;
    END IF;

    SELECT count(*) INTO v_integrantes FROM project_group_member WHERE project_group_id = v_grupo.id;
    IF v_integrantes >= v_m.max_members THEN
        RAISE EXCEPTION 'El grupo % ya tiene el máximo de % integrantes.', v_grupo.name, v_m.max_members;
    END IF;

    INSERT INTO project_group_member (project_group_id, student_id)
    VALUES (v_grupo.id, p_estudiante_id);

    RAISE NOTICE '[sp_agregar_integrante] % entra al grupo "%" (% de % integrantes; mínimo %).',
        v_nombre, v_grupo.name, v_integrantes + 1, v_m.max_members, v_m.min_members;
END;
$$;

COMMENT ON PROCEDURE sp_agregar_integrante(BIGINT, BIGINT) IS
    'Agrega un estudiante a un grupo validando programa, un grupo por momento, cupo y fechas.';
