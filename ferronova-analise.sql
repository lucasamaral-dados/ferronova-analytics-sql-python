-- =====================================================================
-- FerroNova — Gestão de Estoques em SQL
-- Autor: Lucas Amaral · Dados sintéticos (jul/2024 a jun/2026)
-- Banco: SQLite 3.25+ (window functions). Sintaxe compatível, com
-- pequenos ajustes, com PostgreSQL e SQL Server.
-- Tabelas: dim_calendario, dim_produto, dim_planta, dim_fornecedor,
--          dim_tipo_movimento, fato_movimentacao, fato_saldo_semanal,
--          param_metas
-- =====================================================================


-- ---------------------------------------------------------------------
-- Q1. Quanto vale o estoque hoje e como ele se divide por categoria?
-- Técnicas: CTE, subconsulta escalar, SUM() OVER () para % do total
-- ---------------------------------------------------------------------
WITH ultima AS (
    SELECT MAX(datasemana) AS dt FROM fato_saldo_semanal
),
por_categoria AS (
    SELECT p.categoria,
           SUM(s.saldovalor) AS valor
    FROM fato_saldo_semanal s
    JOIN dim_produto p ON p.sku = s.sku
    WHERE s.datasemana = (SELECT dt FROM ultima)
    GROUP BY p.categoria
)
SELECT categoria,
       ROUND(valor / 1e6, 1)                         AS valor_mi,
       ROUND(100.0 * valor / SUM(valor) OVER (), 1)  AS pct_total
FROM por_categoria
ORDER BY valor DESC;


-- ---------------------------------------------------------------------
-- Q2. Quais categorias giram abaixo da meta?
-- Giro = consumo anualizado ÷ estoque médio semanal (mesma regra do Power BI)
-- Técnicas: múltiplas CTEs, JOIN com tabela de metas, CASE
-- ---------------------------------------------------------------------
WITH dias AS (
    SELECT COUNT(*) AS n FROM dim_calendario
),
consumo AS (
    SELECT p.categoria, SUM(m.valor) AS valor_consumo
    FROM fato_movimentacao m
    JOIN dim_tipo_movimento t ON t.tipomovid = m.tipomovid
    JOIN dim_produto p        ON p.sku = m.sku
    WHERE t.fluxo IN ('Consumo', 'Venda')
    GROUP BY p.categoria
),
saldo_semana AS (
    SELECT p.categoria, s.datasemana, SUM(s.saldovalor) AS valor
    FROM fato_saldo_semanal s
    JOIN dim_produto p ON p.sku = s.sku
    GROUP BY p.categoria, s.datasemana
),
estoque_medio AS (
    SELECT categoria, AVG(valor) AS valor_medio
    FROM saldo_semana
    GROUP BY categoria
)
SELECT c.categoria,
       ROUND(c.valor_consumo * 365.0 / d.n / e.valor_medio, 1)   AS giro,
       mt.meta_giro,
       CASE WHEN c.valor_consumo * 365.0 / d.n / e.valor_medio >= mt.meta_giro
            THEN 'na meta' ELSE 'abaixo da meta' END              AS status
FROM consumo c
JOIN estoque_medio e ON e.categoria = c.categoria
JOIN param_metas mt  ON mt.categoria = c.categoria
CROSS JOIN dias d
ORDER BY giro;


-- ---------------------------------------------------------------------
-- Q3. Quanto capital está parado, por faixa de aging?
-- Técnicas: CASE para faixas, agregação condicional, % do total com window
-- ---------------------------------------------------------------------
WITH atual AS (
    SELECT *
    FROM fato_saldo_semanal
    WHERE datasemana = (SELECT MAX(datasemana) FROM fato_saldo_semanal)
      AND saldoqtd > 0
)
SELECT CASE
           WHEN diassemmovimento <= 90  THEN '1. até 90 dias (ativo)'
           WHEN diassemmovimento <= 180 THEN '2. 91 a 180 dias (slow-moving)'
           ELSE                              '3. acima de 180 dias (dead stock)'
       END                                                   AS faixa,
       COUNT(*)                                              AS posicoes_sku_planta,
       ROUND(SUM(saldovalor) / 1e6, 1)                       AS valor_mi,
       ROUND(100.0 * SUM(saldovalor) / SUM(SUM(saldovalor)) OVER (), 1) AS pct_valor
FROM atual
GROUP BY faixa
ORDER BY faixa;


-- ---------------------------------------------------------------------
-- Q4. Quais são os 10 itens parados de maior valor? (lista de ação)
-- Técnicas: RANK() OVER, JOIN com produto e planta
-- ---------------------------------------------------------------------
WITH atual AS (
    SELECT s.sku, s.plantaid, s.saldovalor, s.diassemmovimento
    FROM fato_saldo_semanal s
    WHERE s.datasemana = (SELECT MAX(datasemana) FROM fato_saldo_semanal)
      AND s.saldoqtd > 0
      AND s.diassemmovimento > 90
),
ranqueado AS (
    SELECT a.*, RANK() OVER (ORDER BY a.saldovalor DESC) AS posicao
    FROM atual a
)
SELECT r.posicao,
       p.produto,
       p.categoria,
       pl.planta,
       r.diassemmovimento                AS dias_parado,
       ROUND(r.saldovalor / 1e6, 2)      AS valor_mi
FROM ranqueado r
JOIN dim_produto p ON p.sku = r.sku
JOIN dim_planta pl ON pl.plantaid = r.plantaid
WHERE r.posicao <= 10
ORDER BY r.posicao;


-- ---------------------------------------------------------------------
-- Q5. Curva ABC pelo consumo: quantos SKUs concentram 80% do valor?
-- Técnicas: soma acumulada com SUM() OVER (ORDER BY ... ROWS ...)
-- ---------------------------------------------------------------------
WITH consumo_sku AS (
    SELECT m.sku, SUM(m.valor) AS consumo
    FROM fato_movimentacao m
    JOIN dim_tipo_movimento t ON t.tipomovid = m.tipomovid
    WHERE t.fluxo IN ('Consumo', 'Venda')
    GROUP BY m.sku
),
acumulado AS (
    SELECT sku, consumo,
           SUM(consumo) OVER (ORDER BY consumo DESC
                              ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW)
             / SUM(consumo) OVER ()                       AS pct_acumulado
    FROM consumo_sku
),
classificado AS (
    SELECT sku, consumo,
           CASE WHEN pct_acumulado <= 0.80 THEN 'A'
                WHEN pct_acumulado <= 0.95 THEN 'B'
                ELSE 'C' END                              AS classe
    FROM acumulado
)
SELECT classe,
       COUNT(*)                                             AS skus,
       ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER (), 1)   AS pct_skus,
       ROUND(100.0 * SUM(consumo) / SUM(SUM(consumo)) OVER (), 1) AS pct_consumo
FROM classificado
GROUP BY classe
ORDER BY classe;


-- ---------------------------------------------------------------------
-- Q6. Existe sazonalidade? Valor de fechamento mês a mês e variação
-- Técnicas: CTE com último saldo do mês, LAG() para variação mensal
-- ---------------------------------------------------------------------
WITH fechamento AS (
    SELECT substr(datasemana, 1, 7) AS mes, MAX(datasemana) AS ultima_semana
    FROM fato_saldo_semanal
    GROUP BY substr(datasemana, 1, 7)
),
valor_mes AS (
    SELECT f.mes, SUM(s.saldovalor) AS valor
    FROM fechamento f
    JOIN fato_saldo_semanal s ON s.datasemana = f.ultima_semana
    GROUP BY f.mes
)
SELECT mes,
       ROUND(valor / 1e9, 2)                                             AS valor_bi,
       ROUND(100.0 * (valor - LAG(valor) OVER (ORDER BY mes))
                   / LAG(valor) OVER (ORDER BY mes), 1)                  AS var_mes_pct
FROM valor_mes
ORDER BY mes;


-- ---------------------------------------------------------------------
-- Q7. Ruptura por planta e categoria contra a meta
-- Técnicas: agregação condicional (AVG de flag), JOIN com metas
-- ---------------------------------------------------------------------
SELECT pl.planta,
       p.categoria,
       ROUND(100.0 * AVG(s.ruptura), 2)          AS ruptura_pct,
       ROUND(100.0 * mt.meta_ruptura_pct, 1)     AS meta_pct,
       SUM(s.rupturaqtd)                         AS qtd_perdida
FROM fato_saldo_semanal s
JOIN dim_produto p ON p.sku = s.sku
JOIN dim_planta pl ON pl.plantaid = s.plantaid
JOIN param_metas mt ON mt.categoria = p.categoria
GROUP BY pl.planta, p.categoria
HAVING SUM(s.ruptura) > 0
ORDER BY ruptura_pct DESC
LIMIT 8;


-- ---------------------------------------------------------------------
-- Q8. Acuracidade de inventário por categoria contra a meta
-- Acuracidade = 1 − divergência bruta dos ajustes ÷ estoque médio
-- Técnicas: CTEs independentes, JOIN de agregações, comparação com meta
-- ---------------------------------------------------------------------
WITH ajustes AS (
    SELECT p.categoria, SUM(ABS(m.valor)) AS divergencia, COUNT(*) AS qtd_ajustes
    FROM fato_movimentacao m
    JOIN dim_tipo_movimento t ON t.tipomovid = m.tipomovid
    JOIN dim_produto p        ON p.sku = m.sku
    WHERE t.fluxo = 'Ajuste'
    GROUP BY p.categoria
),
estoque_medio AS (
    SELECT categoria, AVG(valor) AS valor_medio
    FROM (SELECT p.categoria, s.datasemana, SUM(s.saldovalor) AS valor
          FROM fato_saldo_semanal s
          JOIN dim_produto p ON p.sku = s.sku
          GROUP BY p.categoria, s.datasemana)
    GROUP BY categoria
)
SELECT a.categoria,
       a.qtd_ajustes,
       ROUND(a.divergencia / 1e6, 1)                              AS divergencia_mi,
       ROUND(100.0 * (1 - a.divergencia / e.valor_medio), 1)      AS acuracidade_pct,
       ROUND(100.0 * mt.meta_acuracidade, 1)                      AS meta_pct
FROM ajustes a
JOIN estoque_medio e ON e.categoria = a.categoria
JOIN param_metas mt  ON mt.categoria = a.categoria
ORDER BY acuracidade_pct;
