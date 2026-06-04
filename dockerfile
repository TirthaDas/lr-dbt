FROM python:3.11-slim

WORKDIR /usr/app

COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

COPY . .

WORKDIR /usr/app/lr_dbt

CMD ["sh", "-c", "dbt deps && dbt seed && dbt run && dbt test"]