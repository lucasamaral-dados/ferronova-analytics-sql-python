# FerroNova — Gestão de Estoques Ponta a Ponta (SQL + Python + Power BI)

Case analítico ponta a ponta sobre um banco simulado de **143 mil registros** de estoques industriais, cobrindo validação em **SQL**, previsão e simulação de reposição em **Python** e painel executivo em **Power BI** (47 medidas DAX).

> *Todos os dados deste repositório são simulados para fins de demonstração técnica.*

## 📂 Arquivos do Projeto
- `ferronova-analise.sql` — 8 consultas de negócio com **CTEs e Window Functions** (giro, DIO, curva ABC/XYZ, aging, ruptura e acuracidade), validando os números do painel Power BI.
- `ferronova-reposicao.ipynb` — Notebook em **Python (`pandas`, `statsmodels`)** com backtest de 5 métodos de previsão de consumo, estoque de segurança, ponto de pedido e simulação de política de reposição de 52 semanas.
- `ferronova-sqlite.zip` — Base SQLite simulada utilizada nas consultas e no notebook.
- `ferronova-python-relatorio-tecnico.pdf` — Relatório técnico completo com metodologia e resultados.

## 🔗 Visualização Interativa
- Painel Power BI, análise SQL e detalhes do projeto: [lucasamaral-dados.vercel.app](https://lucasamaral-dados.vercel.app/)
