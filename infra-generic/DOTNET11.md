# Preparação do runtime .NET 11

O modo padrão `managed-dotnet10` preserva o runtime atual. O modo explícito `dotnet11-custom-al2023` seleciona `provided.al2023` e exige o bootstrap, três arquivos ICU 67 app-local e `DOTNET_SYSTEM_GLOBALIZATION_APPLOCALICU=67`.

O modo customizado também exige um nome de assembly seguro no handler, os arquivos `.dll`, `.deps.json` e `.runtimeconfig.json` da aplicação e as bibliotecas `libcoreclr.so`, `libhostfxr.so` e `libhostpolicy.so` no diretório de publicação.

As verificações de Terraform conferem apenas presença de arquivos e configuração. Não comprovam o conteúdo, a arquitetura, a permissão executável, a proveniência ou a segurança do pacote. O CI/CD atual ainda não gera nem valida um pacote de entrega .NET 11, nem seleciona este modo. Não aplicar a mudança de runtime nos ambientes até adaptar e validar empacotamento, atualização de segurança, observabilidade, rollback e testes integrados.

O verificador experimental `validate_dotnet11_publish.py DIRETORIO ASSEMBLY` acrescenta uma checagem estrutural da pasta, recusando links e arquivos especiais e limitando o tamanho total, além de conferir nomes, cabeçalhos ELF x86-64, runtimeconfig e permissão de execução no Linux. Ele não valida todo o conteúdo, autenticidade, vulnerabilidades ou a execução e ainda não está integrado ao CD.

O montador experimental `stage_dotnet11_synthetic.py PUBLISH ICU_DIR NOVA_PASTA ASSEMBLY` prepara uma pasta apenas para testes sintéticos e a submete ao verificador. Ele substitui os arquivos appsettings por uma configuração sintética, mas não garante ausência de segredos em outros arquivos. Não é um empacotador de produção e não está integrado ao CD.

`terraform test` usa provedores simulados e arquivos sintéticos, que não são executáveis ou bibliotecas reais. Nenhum recurso AWS é criado pelos testes.
