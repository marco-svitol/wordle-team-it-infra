# Dismissione della beta SQL

## Prima del piano

1. Verificare che il pacchetto API distribuito usi Azure Tables per squadre e risultati. Controllare che la Function punti a `WordleTeamsV1` senza esportare le impostazioni. Verificare il funzionamento di squadre e classifiche.
2. In Azure SQL controllare database, regole firewall, repliche, endpoint privati e connessioni riuscite. Confermare con i responsabili l'assenza di client esterni anche saltuari. Prima di eliminare il server concordare la conservazione dei dati e verificare un eventuale backup indipendente. La pausa automatica da sola non dimostra l'abbandono.
3. Controllare lo state beta con `terraform state list` e verificare i nomi nel piano. Non usare `state rm`. Tenere separata questa operazione dal rilascio del calendario 2.0.

## Piano atteso e verifica

| Indirizzo | Operazione |
| --- | --- |
| `azurerm_mssql_virtual_network_rule.integration` | Eliminare la regola di rete SQL |
| `azapi_resource.database` | Eliminare il solo database applicativo precedente |
| `azurerm_mssql_server.beta` | Eliminare il server dopo le risorse figlie |
| `azurerm_function_app_flex_consumption.beta` | Rimuovere in-place solo `SQL_SERVER_FQDN`, `SQL_DATABASE_NAME` e `SQL_MANAGED_IDENTITY_CLIENT_ID`. Prevedere un possibile riavvio |

La regola firewall manuale viene eliminata insieme al server. Se serve revocarla prima, verificare l'indirizzo e il proprietario nel portale SQL. Conservare VNet, subnet delegata e collegamento della Function. Valutare il service endpoint Microsoft.Sql in un secondo momento dopo la rimozione della regola e la verifica di eventuali altri utilizzatori.

Fermarsi se il piano iniziale differisce dalla tabella. Preservare storage, container di deploy, state, monitoraggio, identità e autorizzazioni. Dopo l'apply approvato verificare squadre, risultati e accesso API, poi ripetere il piano per verificare l'assenza di modifiche. Rimuovere le variabili GitHub beta `SQL_SERVER_NAME`, `SQL_ADMIN_LOGIN` e `SQL_ADMIN_OBJECT_ID` solo dopo il passaggio definitivo.

## Vecchio accesso giocatori

Nel tenant **esterno** controllare registrazioni, applicazioni aziendali, accessi e flussi utente. Verificare gli ID client e le dipendenze prima di dissociare la SPA dal flusso Email OTP. Eliminare soltanto la SPA e l'API obsolete dopo aver escluso altri client dello scope `access_as_user`. Verificare i service principal residui e rimuovere il flusso solo se esclusivo. Conservare le identità OIDC operative.

Per dismettere l'intera directory verificare separatamente utenti, altre applicazioni, domini, sottoscrizioni e requisiti di conservazione. Seguire i controlli di eliminazione del tenant in Entra e verificare il collegamento di fatturazione in Azure. Non cancellare il gruppo di risorse per scollegare il tenant.
