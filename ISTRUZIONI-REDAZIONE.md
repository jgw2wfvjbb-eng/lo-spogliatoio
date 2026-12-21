# Attivare la redazione centrale di Lo Spogliatoio

Questa procedura abilita un solo account come redattore globale dei voti. I voti pubblicati nell'archivio centrale vengono letti da tutte le leghe che usano la stessa stagione.

## Prima di iniziare

- Il progetto Supabase deve essere collegato all'app.
- Devi aver creato il tuo account ed effettuato almeno un accesso.
- Non condividere password, chiavi segrete o la chiave `service_role` con nessuno.

## 1. Applica le migrazioni

Nel pannello Supabase apri **SQL Editor** ed esegui, nell'ordine, lo schema iniziale e le migrazioni dalla v2 alla v12:

1. `supabase-schema.sql`
2. `supabase-migration-profile-team.sql`
3. `supabase-migration-market.sql`
4. `supabase-migration-community.sql`
5. `supabase-migration-social-v5.sql`
6. `supabase-migration-notifications-v6.sql`
7. `supabase-migration-rosters-v7.sql`
8. `supabase-migration-calendar-v8.sql`
9. `supabase-migration-lineups-v9.sql`
10. `supabase-migration-scores-v10.sql`
11. `supabase-migration-global-scores-v11.sql`
12. `supabase-migration-global-results-v12.sql`

Esegui ogni file una volta e verifica che Supabase termini senza errori. Se alcune migrazioni sono già state applicate, non rieseguire alla cieca le versioni precedenti: controlla prima lo stato del database.

## 2. Recupera l'ID del tuo account

In Supabase vai in **Authentication → Users**, apri l'utente con la tua email e copia il suo **User UID**. È un identificativo UUID, non la password.

## 3. Abilita il redattore globale

Nel SQL Editor esegui questa query sostituendo il valore di esempio con il tuo User UID:

```sql
insert into public.platform_admins(user_id)
values ('INCOLLA-QUI-IL-TUO-USER-UID')
on conflict (user_id) do nothing;
```

Non inserire l'email al posto dell'UID. Non rendere pubblica la tabella degli amministratori e non concedere questo ruolo agli altri partecipanti.

## 4. Verifica nell'app

1. Ricarica Lo Spogliatoio e accedi con lo stesso account.
2. Apri **Voti e punteggi** dalla Home.
3. Dovresti vedere gli strumenti riservati all'amministratore: inserimento manuale, catalogo giocatori e import CSV.
4. Inserisci un voto di prova su una giornata non ufficiale o su un ambiente di test, poi controlla che venga letto dall'archivio centrale.

## Cosa fa il ruolo

- Solo l'account presente in `platform_admins` può creare/modificare/eliminare i voti globali e aggiungere giocatori al catalogo.
- Gli altri utenti autenticati possono consultare i voti, non modificarli.
- La pubblicazione aggiorna i risultati delle partite quando sono presenti formazioni complete e voti disponibili.
- L'import CSV è manuale: usa solo file e fonti il cui utilizzo è autorizzato. Non è attivo uno scaricamento automatico dei voti editoriali.

## Limiti da tenere presenti

- Le migrazioni v11 e v12 sono state preparate nel repository ma devono essere eseguite e verificate sul progetto Supabase reale.
- Il collegamento dei giocatori al catalogo richiede corrispondenze non ambigue; in caso di omonimie è preferibile verificare manualmente.
- Prima di usare i risultati in una lega reale, verifica almeno una giornata completa con formazioni, sostituzioni e bonus/malus.
