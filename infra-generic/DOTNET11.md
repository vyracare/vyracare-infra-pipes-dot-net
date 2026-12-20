# Preparação e validação do runtime .NET 11

As seis APIs publicadas continuam no runtime gerenciado .NET 10. O caminho experimental existente em `infra-generic` ainda configura o recurso `backend_api` da API chamadora; portanto, ele não é o piloto isolado.

O root `infra-dotnet11-pilot` define uma função separada `vyracare-dotnet11-pilot-dev` e alias `dotnet11-pilot`, com `enable_pilot=false` por padrão. Os testes Terraform verificam o modo desligado, o plano sintético da função dedicada e a rejeição de inputs incompletos. Ele não aponta a API Gateway, não altera alias `live` e não foi aplicado.

O workflow `ci-dotnet11-synthetic.yml` é um fluxo `workflow_call` de empacotamento e smoke local com configuração sintética. Ele não publica na AWS. O verificador `validate_dotnet11_publish.py` confere estrutura do pacote, tamanho, symlinks, ELF Linux x86-64, bootstrap e frameworks .NET 11. O montador sintético sobrescreve `appsettings` com valores sintéticos; esses checks não provam que um pacote real não contém credenciais.

Antes de habilitar o root isolado, ainda faltam inputs externos que não devem ser inventados: bucket privado/versionado de artefatos, chave/versão imutável e digest produzidos pelo estágio, três SSM SecureString ARNs dedicados, KMS key ARNs correspondentes, ARN do provedor GitHub OIDC e backend remoto/locking de Terraform. A integração no aplicativo requer os nomes de parâmetro que o bootstrapper de Tenancy já suporta. Não houve upload, criação de função, mudança IAM real, smoke em AWS ou piloto no Lambda gerenciado/custom.

Os testes com provedores simulados validam somente configuração Terraform. Nenhum recurso AWS foi criado ou alterado.
