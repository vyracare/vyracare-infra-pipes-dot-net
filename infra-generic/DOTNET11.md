# PreparaÃ§Ã£o e validaÃ§Ã£o do runtime .NET 11

## Estado efetivo do cÃ³digo â€” inventÃ¡rio de 21/12/2026

A leitura das refs remotas atuais mostra .NET 10 como o cÃ³digo efetivo nas branches `main` e `develop`. Todos os `.csproj` consultados nessas refs declaram `net10.0`, e os `global.json` fixam SDK `10.0.405`. Finance nÃ£o tem uma branch `develop` no inventÃ¡rio atual.

| API | `main` SHA | `develop` SHA | TFM/SDK efetivos |
| --- | --- | --- | --- |
| Appointments | `29ac2458617474ee98f35fe34097d5684817713f` | `05a5be346e9dba7a00725c431278a56de0a25c23` | `net10.0` / `10.0.405` |
| Authentication | `f020c798eb614990413c730a66d0348d3a396416` | `d2a8770379dc03e1ab5b1e7d880ce02bf2b9a0af` | `net10.0` / `10.0.405` |
| Client | `c6c16d6ccf0e0c8e7a2fc494dcc04b6d7e186be3` | `65687d415c41cd704ab2a1a9374d337a48735bf2` | `net10.0` / `10.0.405` |
| Finance | `583f8af515a769514a1f485f54307057059270c5` | â€” (branch ausente) | `net10.0` / `10.0.405` em `main` |
| Proceedings | `70c2988fa4ff3675499ec9a61ef2272f4843fb8c` | `6546a8e8589ab52798e0ee03e9dbf214386678e1` | `net10.0` / `10.0.405` |
| Tenancy | `966eccbb293d500b811ecd0b5abd074f0dcdf1b9` | `1e603dbe3d77f5a8449ae28bd4d0b76df7083f54` | `net10.0` / `10.0.405` |

As seis branches `codex/dotnet11-dev-pilot-20261220` ainda existem separadas e declaram `net11.0`; isso Ã© cÃ³digo candidato, nÃ£o o conteÃºdo atual de `main`/`develop`. As branches efetivas foram rechecadas apÃ³s os documentos de 20/12 e esse estado substitui o snapshot anterior. NÃ£o hÃ¡ caller atual nas workflows remotas inspecionadas de `main`/`develop` que passe `dotnet11-custom-al2023` ao CD genÃ©rico.

## EvidÃªncia do runtime na AWS â€” consulta read-only de 21/12/2026

`aws lambda list-functions` em `us-east-1`, filtrando nomes `vyracare-*`, retornou 18 funÃ§Ãµes das seis APIs; todas mostraram runtime `dotnet10` e pacote `Zip`. A consulta de configuraÃ§Ã£o para a candidata fixa `vyracare-dotnet11-pilot-dev` retornou `ResourceNotFound`. Nenhum piloto .NET 11 estÃ¡ implantado. NÃ£o houve alteraÃ§Ã£o de funÃ§Ã£o, alias, configuraÃ§Ã£o ou ambiente.

Na consulta read-only tambÃ©m nÃ£o apareceram roles com o prefixo fixo `vyracare-dotnet11-pilot-dev` nem buckets com prefixo `vyracare-dotnet11`. Foi encontrado um provider GitHub OIDC, mas isso nÃ£o demonstra que exista role de deploy/trust para o piloto. `ssm:DescribeParameters` retornou `AccessDeniedException`; portanto nÃ£o foi possÃ­vel verificar metadados dos parÃ¢metros dedicados. Nenhum valor de parÃ¢metro foi consultado.

## Estado do caminho de infraestrutura

Os PRs de infraestrutura #37 (merge `703ced3d1b7c1473d1ac15a748d89e90afa3a8a4`), #19 (merge `47388850d5187e797c0481048c2b855eb9fec361`) e #39 (merge `ec9f307b3df1c3ba6a071a6debb847779fa5db74`) estÃ£o integrados. O root `infra-dotnet11-pilot` mantÃ©m `enable_pilot=false` e seus workflows atuais fazem apenas validaÃ§Ã£o, testes sintÃ©ticos e estÃ¡ticos; nÃ£o invocam AWS.

O modo custom existente no workflow genÃ©rico nÃ£o usa esse root isolado: o Terraform genÃ©rico atualiza `aws_lambda_function.backend_api` com o nome fornecido pelo caller e cria o alias `dotnet11-pilot` na mesma funÃ§Ã£o que possui o alias `live`. AlÃ©m disso, a trust do mÃ³dulo isolado espera o environment GitHub `dotnet11-dev-pilot`, mas o job genÃ©rico nÃ£o declara esse environment. Assim, o caminho genÃ©rico nÃ£o Ã© evidÃªncia de piloto isolado nem pode ser tratado como a integraÃ§Ã£o do root novo.

Este PR adiciona uma recusa explÃ­cita no comeÃ§o do workflow genÃ©rico quando `lambda-runtime-mode=dotnet11-custom-al2023`, antes de checkout, credenciais ou Terraform. O modo `managed-dotnet10` continua sendo o default e nÃ£o muda. A trava Ã© preventiva; ela nÃ£o implementa o workflow dedicado que ainda falta para o root `infra-dotnet11-pilot`.

## Inputs e gates ainda necessÃ¡rios para um piloto real

1. Criar/aprovar bucket privado e versionado para artefato imutÃ¡vel; enviar chave, `VersionId` e digest verificado.
2. Definir trÃªs parÃ¢metros SecureString dedicados e as chaves KMS correspondentes. O operador atual nÃ£o consegue consultar metadados SSM (`ssm:DescribeParameters` negado).
3. Criar/revisar role OIDC dedicada com trust restrita ao repo, branch `develop` e GitHub Environment que o workflow efetivamente usa. Ainda nÃ£o foi encontrada role de deploy com o prefixo fixo do piloto.
4. Definir backend remoto Terraform com locking e a workflow de deploy dedicada que chama somente o root isolado. O workflow atual sÃ³ testa esse root.
5. Definir invocaÃ§Ã£o/endpoint de teste e validar startup, SSM/KMS, autorizaÃ§Ã£o, isolamento, logs e rollback do alias candidato.
6. Depois de piloto aprovado, reexecutar CI/build/publish para cada API contra refs atuais e sÃ³ entÃ£o avaliar promoÃ§Ã£o `Dev â†’ HML â†’ Prod`, uma API por vez.

Nenhum `terraform apply`, upload de artefato, chamada de Lambda, mudanÃ§a IAM, criaÃ§Ã£o de recurso ou promoÃ§Ã£o de runtime ocorreu nesta auditoria.

## Checks do PR

A validaÃ§Ã£o local foi limitada Ã  inspeÃ§Ã£o textual do template; Python nÃ£o estÃ¡ disponÃ­vel como executÃ¡vel neste host. O workflow remoto `.NET 11 Custom Runtime Release Path` executa os testes estÃ¡ticos do template, `terraform fmt`, `validate` e `test` sem backend AWS. O resultado remoto serÃ¡ registrado apÃ³s o PR.