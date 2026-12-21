# Preparação e validação do runtime .NET 11

## Estado efetivo do código — inventário de 21/12/2026

A leitura das refs remotas atuais mostra .NET 10 como o código efetivo nas branches `main` e `develop`. Todos os `.csproj` consultados nessas refs declaram `net10.0`, e os `global.json` fixam SDK `10.0.405`. Finance não tem uma branch `develop` no inventário atual.

| API | `main` SHA | `develop` SHA | TFM/SDK efetivos |
| --- | --- | --- | --- |
| Appointments | `29ac2458617474ee98f35fe34097d5684817713f` | `05a5be346e9dba7a00725c431278a56de0a25c23` | `net10.0` / `10.0.405` |
| Authentication | `f020c798eb614990413c730a66d0348d3a396416` | `d2a8770379dc03e1ab5b1e7d880ce02bf2b9a0af` | `net10.0` / `10.0.405` |
| Client | `c6c16d6ccf0e0c8e7a2fc494dcc04b6d7e186be3` | `65687d415c41cd704ab2a1a9374d337a48735bf2` | `net10.0` / `10.0.405` |
| Finance | `583f8af515a769514a1f485f54307057059270c5` | — (branch ausente) | `net10.0` / `10.0.405` em `main` |
| Proceedings | `70c2988fa4ff3675499ec9a61ef2272f4843fb8c` | `6546a8e8589ab52798e0ee03e9dbf214386678e1` | `net10.0` / `10.0.405` |
| Tenancy | `966eccbb293d500b811ecd0b5abd074f0dcdf1b9` | `1e603dbe3d77f5a8449ae28bd4d0b76df7083f54` | `net10.0` / `10.0.405` |

As seis branches `codex/dotnet11-dev-pilot-20261220` ainda existem separadas e declaram `net11.0`; isso é código candidato, não o conteúdo atual de `main`/`develop`. As branches efetivas foram rechecadas após os documentos de 20/12 e esse estado substitui o snapshot anterior. Não há caller atual nas workflows remotas inspecionadas de `main`/`develop` que passe `dotnet11-custom-al2023` ao CD genérico.

## Evidência do runtime na AWS — consulta read-only de 21/12/2026

`aws lambda list-functions` em `us-east-1`, filtrando nomes `vyracare-*`, retornou 18 funções das seis APIs; todas mostraram runtime `dotnet10` e pacote `Zip`. A consulta de configuração para a candidata fixa `vyracare-dotnet11-pilot-dev` retornou `ResourceNotFound`. Nenhum piloto .NET 11 está implantado. Não houve alteração de função, alias, configuração ou ambiente.

Na consulta read-only também não apareceram roles com o prefixo fixo `vyracare-dotnet11-pilot-dev` nem buckets com prefixo `vyracare-dotnet11`. Foi encontrado um provider GitHub OIDC, mas isso não demonstra que exista role de deploy/trust para o piloto. `ssm:DescribeParameters` retornou `AccessDeniedException`; portanto não foi possível verificar metadados dos parâmetros dedicados. Nenhum valor de parâmetro foi consultado.

## Estado do caminho de infraestrutura

Os PRs de infraestrutura #37 (merge `703ced3d1b7c1473d1ac15a748d89e90afa3a8a4`), #19 (merge `47388850d5187e797c0481048c2b855eb9fec361`) e #39 (merge `ec9f307b3df1c3ba6a071a6debb847779fa5db74`) estão integrados. O root `infra-dotnet11-pilot` mantém `enable_pilot=false` e seus workflows atuais fazem apenas validação, testes sintéticos e estáticos; não invocam AWS.

O modo custom existente no workflow genérico não usa esse root isolado: o Terraform genérico atualiza `aws_lambda_function.backend_api` com o nome fornecido pelo caller e cria o alias `dotnet11-pilot` na mesma função que possui o alias `live`. Além disso, a trust do módulo isolado espera o GitHub Environment `dotnet11-dev-pilot`, mas o job genérico não declara esse environment. Assim, o caminho genérico não é evidência de piloto isolado nem pode ser tratado como a integração do root novo.

O PR [#40 da infraestrutura](https://github.com/vyracare/vyracare-infra-pipes-dot-net/pull/40) adiciona uma recusa explícita no começo do workflow genérico quando `lambda-runtime-mode=dotnet11-custom-al2023`, antes de checkout, credenciais ou Terraform. O modo `managed-dotnet10` continua sendo o default e não muda. A trava é preventiva; ela não implementa o workflow dedicado que ainda falta para o root `infra-dotnet11-pilot`.

## Inputs e gates ainda necessários para um piloto real

1. Criar/aprovar bucket privado e versionado para artefato imutável; enviar chave, `VersionId` e digest verificado.
2. Definir três parâmetros SecureString dedicados e as chaves KMS correspondentes. O operador atual não consegue consultar metadados SSM (`ssm:DescribeParameters` negado).
3. Criar/revisar role OIDC dedicada com trust restrita ao repo, branch `develop` e GitHub Environment que o workflow efetivamente usa. Ainda não foi encontrada role de deploy com o prefixo fixo do piloto.
4. Definir backend remoto Terraform com locking e a workflow de deploy dedicada que chama somente o root isolado. O workflow atual só testa esse root.
5. Definir invocação/endpoint de teste e validar startup, acesso SSM/KMS, autorização, isolamento, logs e rollback do alias candidato.
6. Depois de piloto aprovado, reexecutar CI/build/publish para cada API contra refs atuais e só então avaliar promoção `Dev -> HML -> Prod`, uma API por vez.

Nenhum `terraform apply`, upload de artefato, chamada de Lambda, mudança IAM, criação de recurso ou promoção de runtime ocorreu nesta auditoria.

## Checks do PR

O workflow remoto `.NET 11 Custom Runtime Release Path` executa os testes estáticos do template, `terraform fmt`, `validate` e `test` sem backend AWS. Esses checks validam a trava e os caminhos sintéticos; não validam o piloto em AWS.
