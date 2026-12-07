#!/bin/bash
dropdb --if-exists --force reservas                         # comando para apagar a base de dados, --if-exists para nao acusar erro caso nao exista, --force para derrubar outras conexoes que estejam acessando a base de dados, por exemplo o dbeaver
createdb reservas                                           # comando para criar a base de dados vazia
psql -v ON_ERROR_STOP=1 -d reservas -f sql/01_schema.sql    # comando para 1º setar variavel on error para que no primeiro comando com erro na execucao do arquivo sql, o psql pare, 2º -d para indicar o nome da base de dados, 3º -f para indicar o arquivo sql que sera executado
