# Wordle Team IT: infrastruttura beta

Questo repository gestisce solo l'infrastruttura. Il codice e i workflow applicativi sono in `marco-svitol/wordle-team-it`; i rilasci sono indipendenti. Nessuna risorsa viene creata con `init`, `validate` o `plan`. L'apply richiede approvazione esplicita. State, plan e artifact possono contenere dati sensibili: limitarne accesso e conservazione.

La beta usa Azure Functions v4 Flex Consumption con Node 22 e Azure Table Storage.
La tabella `WordleTeamsV1` parte vuota nello Storage Account della Function.
Le risorse SQL della beta precedente restano in Terraform per una pulizia separata.

## 1. Bootstrap state e identita

Queste operazioni sono manuali, fuori dallo state Terraform e precedono `terraform init`. Il resource group beta `rg-wordle-beta` deve gia esistere nella subscription operativa, in `italynorth`; viene gestito fuori da Terraform. Usare un amministratore nel **tenant operativo** della subscription con permessi per creare resource group, storage, managed identity, credenziali federate e assegnazioni RBAC (ad esempio Contributor e Role Based Access Control Administrator/Owner agli scope necessari). La registrazione dei resource provider richiede i relativi permessi subscription. Gli esempi creano risorse: eseguirli solo quando si avvia effettivamente il primo rilascio.

Scegliere nomi univoci e sostituire le variabili; il repository infra GitHub deve esistere con il nome effettivo, e l'ambiente deve chiamarsi `beta`:

```bash
export LOCATION=italynorth RESOURCE_GROUP_NAME=rg-wordle-beta
az login --tenant "$OPERATIONAL_TENANT_ID"
az account set --subscription "$SUBSCRIPTION_ID"
az group create --name "$STATE_RG" --location "$LOCATION"
az storage account create --resource-group "$STATE_RG" --name "$STATE_ACCOUNT" --location "$LOCATION" --sku Standard_LRS --kind StorageV2 --min-tls-version TLS1_2 --allow-blob-public-access false
az storage account blob-service-properties update --account-name "$STATE_ACCOUNT" --resource-group "$STATE_RG" --enable-versioning true
```

Assegnare **Storage Blob Data Contributor** all'amministratore sullo storage di state prima di creare il container con Entra; attendere la propagazione RBAC. Usare un container privato esclusivo; backup/versioning e accesso allo state vanno protetti come dati riservati.

```bash
az storage container create --account-name "$STATE_ACCOUNT" --name "$STATE_CONTAINER" --auth-mode login --public-access off
az identity create --resource-group "$STATE_RG" --name "$TF_IDENTITY" --location "$LOCATION"
az identity federated-credential create --resource-group "$STATE_RG" --identity-name "$TF_IDENTITY" --name github-beta --issuer https://token.actions.githubusercontent.com --subject "repo:$INFRA_GITHUB_REPOSITORY:environment:beta" --audiences api://AzureADTokenExchange
az identity show --resource-group "$STATE_RG" --name "$TF_IDENTITY" --query '{clientId:clientId,principalId:principalId}' -o json
```

L'identita Terraform e distinta da quella di deploy applicativo. Assegnarle:

- **Contributor** sulla subscription: legge il resource group beta esistente e crea le risorse al suo interno. Se si restringe lo scope, assicurare gli stessi permessi sul resource group beta.
- **Role Based Access Control Administrator** (o User Access Administrator) sulla subscription: crea le assegnazioni RBAC delle identita runtime e deploy. E un privilegio elevato; applicare controlli organizzativi e restringerlo quando possibile.
- **Storage Blob Data Contributor** sulla subscription, necessario per creare il container nel nuovo storage applicativo con Entra, e quindi anche per lo state. In alternativa delegare tale ruolo solo sugli scope necessari con una procedura che risolva la creazione iniziale dello storage. L'accesso al container di state e essenziale per leggere/scrivere e bloccare il blob.

Il ruolo Contributor da solo non assegna ruoli RBAC ne concede accesso ai dati blob. L'identita di deploy viene creata da Terraform con il subject OIDC fornito in `application_oidc_subject` e **Website Contributor** sulla sola Function, come raccomandato dall'action Azure. Per beta il subject e `repo:marco-svitol@62987024/wordle-team-it@1486331725:environment:beta` e deve corrispondere esattamente al claim emesso per il workflow applicativo. Questo ruolo consente anche gestione della Function e delle sue impostazioni, non solo upload; non riceve ruoli sullo state. La managed identity runtime ha Storage Blob Data Owner (comprende accesso al container di deploy) e Storage Table Data Contributor per diagnostica sull'account applicativo.

Registrare prima nella subscription i provider necessari: `Microsoft.Resources`, `Microsoft.Storage`, `Microsoft.ManagedIdentity`, `Microsoft.Authorization`, `Microsoft.Network`, `Microsoft.App`, `Microsoft.Web`, `Microsoft.Sql`, `Microsoft.Insights`, `Microsoft.OperationalInsights`. Ad esempio `az provider register --namespace Microsoft.App` e controllare `az provider show --namespace Microsoft.App --query registrationState`. Terraform non registra automaticamente i provider. Verificare che regione e subscription supportino Flex e l'offerta SQL gratuita; quest'ultima puo avere vincoli di regione e numero di database. Usare `az functionapp list-flexconsumption-locations` e la pagina ufficiale dell'offerta, non assumere che un plan confermi l'idoneita.

## 2. Frontend e giocatori

Il frontend usa un invito e una chiave del browser. Configurare
l'origine CORS di GitHub Pages senza path. Le credenziali federate
continuano a servire ai workflow di rilascio e alle identità delle
risorse Azure.

### Dominio personalizzato per GitHub Pages

Per aggiungere `parole.ilciclaio.it`, impostare la variabile GitHub
`PAGES_ADDITIONAL_ORIGINS` dell'environment `beta` a
`["https://parole.ilciclaio.it"]`. In locale, usare
`pages_additional_origins = ["https://parole.ilciclaio.it"]` in `beta.tfvars`.

Eseguire il plan e l'apply Terraform per consentire anche il nuovo dominio
nell'API. Prima di attivare il dominio, esportare le statistiche con
**Includi il profilo squadra** dal sito GitHub Pages. I browser conservano i
salvataggi separatamente per dominio.

Nel repository applicativo, aprire **Settings → Pages → Custom domain** e
inserire `parole.ilciclaio.it`. Nel DNS di `ilciclaio.it`, creare il record
`parole` di tipo `CNAME` con destinazione `marco-svitol.github.io.`.
Quando GitHub ha emesso il certificato, attivare **Enforce HTTPS**.
Sul nuovo sito si può importare il backup nella sezione Impostazioni.

## 3. Configurazione e plan

Copiare `beta.example.tfvars` in `beta.tfvars` non versionato e sostituire tutti i placeholder, scegliendo nomi Azure globalmente univoci. Terraform legge nome e regione del resource group esistente, senza crearlo o importarlo: verificare che `rg-wordle-beta` sia in `italynorth`. Se uno state esistente contiene ancora `azurerm_resource_group.beta`, non applicare un plan che ne preveda la distruzione: dopo aver protetto un backup dello state, rimuovere solo quell'indirizzo con `terraform state rm azurerm_resource_group.beta` e verificare un nuovo plan. Nel repository infra GitHub creare l'Environment **beta**, proteggendolo con reviewer obbligatori e branch autorizzati (ad esempio solo `main`). Impostare nell'Environment queste variabili:

| Variabile | Valore |
| --- | --- |
| `AZURE_TERRAFORM_CLIENT_ID` | client ID dell'identita Terraform bootstrap |
| `APPLICATION_OIDC_SUBJECT` | subject OIDC del workflow applicativo beta: `repo:marco-svitol@62987024/wordle-team-it@1486331725:environment:beta` |
| `AZURE_TENANT_ID`, `AZURE_SUBSCRIPTION_ID` | tenant operativo e subscription |
| `STATE_ACCOUNT`, `STATE_CONTAINER` | storage e container bootstrap |
| `RESOURCE_GROUP_NAME`, `FUNCTION_STORAGE_ACCOUNT_NAME` | RG beta (`rg-wordle-beta`) e storage Function |
| `AZURE_FUNCTION_APP_NAME`, `SQL_SERVER_NAME` | nomi univoci |
| `SQL_ADMIN_LOGIN`, `SQL_ADMIN_OBJECT_ID` | nome e object ID amministratore SQL Entra nel tenant operativo |

Il workflow valida ogni PR; plan su push `main` o avvio manuale, e apply solo con `workflow_dispatch` scegliendo `apply`. Il job plan e quello apply usano entrambi l'Environment beta: i reviewer devono verificare il plan nei log **prima di approvare il job apply**. L'apply usa il plan salvato dello stesso run; GitHub conserva l'artifact per un giorno, quindi limitarne l'accesso. La configurazione OIDC vincola repo e ambiente, non il branch: le restrizioni del GitHub Environment sono essenziali, cosi come proteggere workflow e branch. Per altri ambienti usare variabili, ambiente GitHub, credenziale federata e chiave state separati; il workflow fornito e solo beta.

Per un plan locale, usare un'identita Azure CLI autorizzata per ARM e state, non OIDC GitHub. Dopo `az login` e `az account set`, dalla root infra:

```bash
export ARM_USE_OIDC=false ARM_USE_AZUREAD=true
terraform init -reconfigure -lockfile=readonly \
  -backend-config="storage_account_name=$STATE_ACCOUNT" \
  -backend-config="container_name=$STATE_CONTAINER" \
  -backend-config="key=beta.tfstate" -backend-config="use_oidc=false"
terraform fmt -check -recursive
terraform validate
terraform plan -var-file=beta.tfvars -out=beta.tfplan
terraform show beta.tfplan
terraform show -json beta.tfplan | jq -e '[.planned_values.root_module.resources[] | select(.address == "azapi_resource.database") | .values.body.properties] | length == 1 and .[0].useFreeLimit == true and .[0].freeLimitExhaustionBehavior == "AutoPause"'
```

Controllare le due proprieta nel plan e che non ci siano sostituzioni o modifiche inattese. L'unico proprietario del database nello state e `azapi_resource.database`, basato sull'[esempio Microsoft](https://learn.microsoft.com/azure/azure-sql/database/free-tier?tabs=terraform). `AutoPause` e obbligatorio: se l'offerta non e disponibile, o la creazione fallisce o e incerta, **fermarsi**, controllare lo stato della risorsa e chiedere una decisione sul piano; nessun fallback a pagamento o modifica a `BillOverUsage`. Il plan non garantisce disponibilita, quota o accettazione al momento dell'apply.

## 4. Dopo l'apply

Usare `terraform output -json table_storage` per trovare `WordleTeamsV1`.
Terraform configura la Function con endpoint, nome della tabella e ID
dell'identità gestita. Il ruolo `Storage Table Data Contributor` consente
alla Function di usare la tabella appena creata.

## 5. Rilascio applicazione e controllo drift

`terraform output -json application_github_variables` fornisce tutte le variabili da impostare nell'Environment `beta` del repository applicativo. Include `API_BASE_URL`, `AZURE_TENANT_ID`, `AZURE_SUBSCRIPTION_ID`, `AZURE_DEPLOY_CLIENT_ID`, `AZURE_FUNCTION_APP_NAME`. L'URL API termina in `/api` senza slash finale: il `host.json` applicativo usa il prefisso predefinito e i client aggiungono `/health`, `/teams`, ecc.

Lanciare il workflow manuale `API beta` nel repository applicativo: compila, testa, crea l'artifact e pubblica con OIDC e Azure/functions-action. Poi lanciare `Frontend Pages` con le stesse variabili beta e verificare CORS, creazione squadre e inviti da browser diversi. GitHub Pages usa anche l'Environment `github-pages` per la pubblicazione. La Function espone `/api/health` per verificare che sia in esecuzione.

Per verificare che Terraform non rimpiazzi il pacchetto pubblicato, dopo il deploy annotare nome, ETag e dimensione dei blob nel container `function-deployment` con `az storage blob list --account-name "$FUNCTION_STORAGE_ACCOUNT_NAME" --container-name function-deployment --auth-mode login -o json`, eseguire un nuovo `terraform plan` con gli stessi input e controllare che non preveda sostituzione/update della Function o del container ne operazioni sul pacchetto. Dopo un futuro apply approvato, confrontare nuovamente ETag e testare `/api/health` e un'operazione autenticata. Terraform non specifica `zip_deploy_file`, `WEBSITE_RUN_FROM_PACKAGE` o un blob del pacchetto; il solo plan non dimostra l'esito di un apply non eseguito.

## 6. Consumo e diagnostica

Application Insights usa campionamento 20%, Log Analytics 30 giorni e limite giornaliero 0,1 GB: i limiti possono interrompere la diagnostica e non garantiscono costo zero. Monitorare anche Cost Management, quote e alert di spesa; evitare di registrare token o dati personali.

Per il collaudo dopo il deploy, seguire il [runbook applicativo](https://github.com/marco-svitol/wordle-team-it/blob/feature/initial-commit/docs/beta.md).

## Calendario privato 2.0

La tabella WordleDailySolutionsV1 risiede nello storage applicativo. La Function usa WORDLE_DAILY_TABLE_NAME e la stessa identità runtime, già autorizzata sull’account. WordleTeamsV1 resta invariata. Il calendario è un dato operativo privato da caricare separatamente, mai in Terraform, nello state o negli artifact pubblici. Prima del rilascio del frontend verificare la copertura delle date e la risposta di GET /api/daily. Il piano atteso aggiunge una tabella e aggiorna la Function senza sostituzioni. Fermarsi in caso di distruzioni.
