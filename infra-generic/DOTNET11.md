# Preparação do runtime .NET 11

O modo padrão `managed-dotnet10` preserva o runtime atual. O modo explícito `dotnet11-custom-al2023` seleciona `provided.al2023` e exige o bootstrap, três arquivos ICU 67 app-local e `DOTNET_SYSTEM_GLOBALIZATION_APPLOCALICU=67`.

As verificações de Terraform conferem apenas presença de arquivos e configuração. Não comprovam o conteúdo, a arquitetura, a permissão executável, a proveniência ou a segurança do pacote. O CI/CD atual ainda não gera nem valida um pacote de entrega .NET 11, nem seleciona este modo. Não aplicar a mudança de runtime nos ambientes até adaptar e validar empacotamento, atualização de segurança, observabilidade, rollback e testes integrados.

`terraform test` usa provedores simulados e arquivos sintéticos, que não são executáveis ou bibliotecas reais. Nenhum recurso AWS é criado pelos testes.
