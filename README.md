# Wordle Team IT: infrastruttura beta

Questo repository gestisce solo l'infrastruttura. Il codice e i workflow applicativi sono in `marco-svitol/wordle-team-it`; i rilasci sono indipendenti. Nessuna risorsa viene creata con `init`, `validate` o `plan`. L'apply richiede approvazione esplicita. State, plan e artifact possono contenere dati sensibili: limitarne accesso e conservazione.

La beta usa Function v4 Flex Consumption, Node 22, nessuna istanza always-ready, SQL serverless gratuito, VNet con Service Endpoint SQL e nome pubblico standard. Non usa Private Endpoint, Private DNS, NAT Gateway, Bastion o VM. SQL permette solo la subnet e, temporaneamente, l'IP dell'amministratore. Non esiste la regola `0.0.0.0` per tutti i servizi Azure. L'offerta SQL non ha SLA; storage, rete, Functions e telemetria possono comunque generare costi. Controllare budget e disponibilita regionale prima dell'apply.

## 1. Bootstrap state e identita

Queste operazioni sono manuali, fuori dallo state Terraform e precedono `terraform init`. Il resource group beta `rg-wordle-beta` deve gia esistere nella subscription operativa, in `italynorth`; viene gestito fuori da Terraform. Usare un amministratore nel **tenant operativo** della subscription con permessi per creare resource group, storage, managed identity, credenziali federate e assegnazioni RBAC (ad esempio Contributor e Role Based Access Control Administrator/Owner agli scope necessari). La registrazione dei resource provider richiede i relativi permessi subscription. Non usare il tenant External dei giocatori. Gli esempi creano risorse: eseguirli solo quando si avvia effettivamente il primo rilascio.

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

## 2. External ID

Nel portale Entra creare/selezionare un **tenant External** per i giocatori, distinto dal tenant operativo. Conservare tenant ID e sottodominio. Nel tenant External:

1. Creare la registrazione `Wordle Team IT API`. In **Expose an API** impostare un Application ID URI, ad esempio `api://<API_CLIENT_ID>`, e creare lo scope delegato `access_as_user`. In manifest impostare `api.requestedAccessTokenVersion` a `2` e verificare che i token abbiano `aud` uguale all'ID client API, `tid` del tenant External e scope `access_as_user`.
2. Creare `Wordle Team IT Web`, piattaforma **Single-page application**, redirect URI esatta `https://marco-svitol.github.io/wordle-team-it/` (incluso slash finale). Non usare segreti nella SPA. In API permissions aggiungere il permesso delegato `Wordle Team IT API / access_as_user` e concedere il consenso appropriato.
3. In **External Identities > User flows** creare un flusso di registrazione/accesso, abilitare l'identita email con **one-time passcode**, associare `Wordle Team IT Web` al flusso e verificare l'accesso. Abilitare il provider email OTP nel tenant se richiesto. Non sostituire con B2C o con il tenant operativo.
4. Recuperare gli ID client SPA/API, tenant ID, URI dello scope completo e authority del tenant, ad esempio `https://<tenant-subdomain>.ciamlogin.com/<external-tenant-id>`. Verificare il documento OIDC `<authority>/v2.0/.well-known/openid-configuration`; il frontend e la Function devono usare la stessa authority.

L'origine CORS e `https://marco-svitol.github.io` senza path; la redirect URI comprende il path del repository. Per un dominio o repo diverso aggiornare sia input Terraform sia registrazione SPA. Riferimento: [External ID](https://learn.microsoft.com/entra/external-id/customers/overview-customers-ciam).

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
| `ENTRA_EXTERNAL_TENANT_ID`, `ENTRA_AUTHORITY` | tenant e authority External |
| `SPA_CLIENT_ID`, `API_CLIENT_ID`, `API_SCOPE` | registrazioni e scope completi |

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

## 4. Dopo l'apply: verifiche e migrazioni

Prima di usare il database, verificare in portale **Compute + storage** e via ARM i due valori (la chiamata e control-plane, non interroga il database):

```bash
az rest --method get --url "https://management.azure.com/subscriptions/$SUBSCRIPTION_ID/resourceGroups/$RESOURCE_GROUP_NAME/providers/Microsoft.Sql/servers/$SQL_SERVER_NAME/databases/$SQL_DATABASE_NAME?api-version=2023-08-01" --query '{free:properties.useFreeLimit,exhaustion:properties.freeLimitExhaustionBehavior,status:properties.status}'
az sql server vnet-rule list --resource-group "$RESOURCE_GROUP_NAME" --server "$SQL_SERVER_NAME" -o table
az sql server firewall-rule list --resource-group "$RESOURCE_GROUP_NAME" --server "$SQL_SERVER_NAME" -o table
```

Devono risultare `true`, `AutoPause`, la sola subnet di integrazione e nessuna regola IP; il portale SQL deve mostrare **Selected networks**, non accesso a tutte le reti o Azure services. Verificare anche la subnet delegata, il Service Endpoint e l'integrazione della Function. In caso di errore o risorsa non verificabile fermarsi. Un'eventuale propagazione RBAC potrebbe richiedere alcuni minuti.

Stampare `terraform output -json sql_bootstrap`: usare `runtime_identity_name`, `runtime_principal_id` (object ID) e `runtime_client_id`; il nome FQDN deve essere `<server>.database.windows.net`. Per accedere dal PC usare un solo IPv4 pubblico effettivo, non `0.0.0.0`, e un amministratore Entra SQL del tenant operativo:

```bash
az sql server firewall-rule create --resource-group "$RESOURCE_GROUP_NAME" --server "$SQL_SERVER_NAME" --name temporary-admin --start-ip-address "$ADMIN_PUBLIC_IP" --end-ip-address "$ADMIN_PUBLIC_IP"
```

Connessi al database beta come amministratore Entra, creare prima l'utente contenuto usando il nome univoco dal relativo output:

```sql
CREATE USER [wordle-team-it-beta-runtime] FROM EXTERNAL PROVIDER;
```

Sostituire il nome con `runtime_identity_name`. Per nomi duplicati usare `WITH OBJECT_ID = '<runtime_principal_id>'` con un alias che inizi con il nome dell'identita e un suffisso; l'object/principal ID non e l'ID client. Verificare che il SID SQL convertito a `uniqueidentifier` corrisponda al `runtime_client_id`. Se la risoluzione Entra fallisce verificare permessi Directory e versione SQL, senza concedere privilegi applicativi aggiuntivi. Dal repository applicativo eseguire le migrazioni con un'identita amministrativa separata, non con la managed identity runtime:

```bash
export SQL_SERVER_FQDN="<server>.database.windows.net" SQL_DATABASE_NAME="<database>"
./sql/migrate.sh
sqlcmd -S "tcp:$SQL_SERVER_FQDN,1433" -d "$SQL_DATABASE_NAME" -G -b -i sql/verify.sql
```

`migrate.sh` usa `sqlcmd -G`: su Linux usare la variante Go compatibile con Azure CLI DefaultAzureCredential e autenticarsi con `az login`; la variante ODBC interpreta `-G` diversamente. L'identita di migrazione richiede permessi DDL e sulla tabella migrazioni (per il primo rilascio usare l'amministratore SQL); revocare eventuali privilegi temporanei a un migratore dedicato. Dopo la migrazione assegnare alla sola identita runtime i permessi effettivi dell'app, sostituendo il nome:

```sql
GRANT SELECT, INSERT, UPDATE ON OBJECT::dbo.Profiles TO [wordle-team-it-beta-runtime];
GRANT SELECT, INSERT ON OBJECT::dbo.Teams TO [wordle-team-it-beta-runtime];
GRANT SELECT, INSERT ON OBJECT::dbo.Members TO [wordle-team-it-beta-runtime];
GRANT SELECT, INSERT ON OBJECT::dbo.Invites TO [wordle-team-it-beta-runtime];
GRANT SELECT, INSERT ON OBJECT::dbo.Results TO [wordle-team-it-beta-runtime];
```

Non assegnare `db_owner` o DDL al runtime. Rivalutare i grant con ogni nuova migrazione. Chiudere connessioni e strumenti SQL, quindi rimuovere l'IP temporaneo anche in caso di errore o interruzione e verificare che la lista sia vuota. La regola e fuori Terraform e non va lasciata attiva:

```bash
az sql server firewall-rule delete --resource-group "$RESOURCE_GROUP_NAME" --server "$SQL_SERVER_NAME" --name temporary-admin
az sql server firewall-rule list --resource-group "$RESOURCE_GROUP_NAME" --server "$SQL_SERVER_NAME" -o table
```

## 5. Rilascio applicazione e controllo drift

`terraform output -json application_github_variables` fornisce tutte le variabili da impostare nell'Environment `beta` del repository applicativo. Include `API_BASE_URL`, `ENTRA_EXTERNAL_TENANT_ID`, `ENTRA_AUTHORITY`, `SPA_CLIENT_ID`, `API_SCOPE`, `SPA_REDIRECT_URI`, `AZURE_TENANT_ID`, `AZURE_SUBSCRIPTION_ID`, `AZURE_DEPLOY_CLIENT_ID`, `AZURE_FUNCTION_APP_NAME`. L'URL API termina in `/api` senza slash finale: il `host.json` applicativo usa il prefisso predefinito e i client aggiungono `/health`, `/teams`, ecc. La Function riceve automaticamente le impostazioni SQL e Entra descritte negli input; il client ID API non e il client ID SPA.

Lanciare il workflow manuale `API beta` nel repository applicativo: compila, testa, crea l'artifact e pubblica con OIDC e Azure/functions-action. Poi lanciare `Frontend Pages` con le stesse variabili beta e verificare login, CORS e operazioni utente. GitHub Pages usa anche l'Environment `github-pages` per la pubblicazione. La Function espone `/api/health`, che non interroga SQL.

Per verificare che Terraform non rimpiazzi il pacchetto pubblicato, dopo il deploy annotare nome, ETag e dimensione dei blob nel container `function-deployment` con `az storage blob list --account-name "$FUNCTION_STORAGE_ACCOUNT_NAME" --container-name function-deployment --auth-mode login -o json`, eseguire un nuovo `terraform plan` con gli stessi input e controllare che non preveda sostituzione/update della Function o del container ne operazioni sul pacchetto. Dopo un futuro apply approvato, confrontare nuovamente ETag e testare `/api/health` e un'operazione autenticata. Terraform non specifica `zip_deploy_file`, `WEBSITE_RUN_FROM_PACKAGE` o un blob del pacchetto; il solo plan non dimostra l'esito di un apply non eseguito.

## 6. Consumo e diagnostica

L'offerta gratuita si sospende dopo **15 minuti di inattivita**: la richiesta successiva puo causare un risveglio lento e un errore temporaneo, poi riprovare. Distinto da questo, esauriti i vCore-second gratuiti mensili `AutoPause` blocca il database fino all'inizio del mese successivo: i retry non lo riattivano. Dal portale SQL Overview controllare **Free monthly vCore amount** e in Metrics **Free amount remaining/consumed**, e predisporre un alert prima dell'esaurimento. Controllare anche status della risorsa e i 503 dell'app; non dedurre la causa dal solo 503. Non usare sonde periodiche che interrogano SQL e mantenere chiuse le connessioni inutilizzate.

Application Insights usa campionamento 20%, Log Analytics 30 giorni e limite giornaliero 0,1 GB: i limiti possono interrompere la diagnostica e non garantiscono costo zero. Monitorare anche Cost Management, quote e alert di spesa; evitare di registrare token o dati personali. Il traffico verso SQL usa il Service Endpoint dalla subnet, mentre il resto non viene forzato nella VNet. SQL ha endpoint pubblico ma accetta solo le reti autorizzate: non e un Private Endpoint.