# Backup and restore (shared core): ways it can fail, written before the code

Used by Wagebird, Wrenchnote and Housetally (Tipwell has its own, older
service with the same rules). One backup file holds every table of the app's
database, and for Housetally every photo and receipt as well.

| # | Failure | Required behaviour |
|---|---|---|
| 1 | The chosen file isn't a backup (a photo, a PDF, a cut-off download) | Refuse: "This isn't a backup file", data untouched |
| 2 | It is another app's backup (a Wrenchnote file picked in Wagebird) | Refuse, naming the app it came from |
| 3 | Made by a newer version of the app (newer format or database) | Refuse: "Update the app to restore this backup" |
| 4 | Edited by hand, or bytes lost in transit | sha256 of the data doesn't match: refuse |
| 5 | A table or column the app doesn't have | Refuse before deleting anything |
| 6 | A row that breaks the database's rules (a shift whose job is missing, a duplicate id, a wrong type) | Whole restore rolls back; refuse with the database's reason |
| 7 | Restore fails half way (crash, disk full) | One transaction: every table is replaced or none is |
| 8 | Person picks the wrong, older file | Preview first: when it was made and how many rows of each kind. A safety copy of the current data is saved before replacing |
| 9 | Restoring an empty backup over real data | The preview says it is empty and that everything will be replaced |
| 10 | Photos (Housetally) in the backup are missing or damaged | Each file has its own sha256; refuse before replacing anything |
| 11 | Photos on the phone that the backup doesn't know | Removed only after the database restore succeeds; new files are written first |
| 12 | The screen still shows the old data after a restore | Every table is marked changed, so every list redraws |
| 13 | Automatic backups pile up | Keep the newest 7 daily and the newest 3 safety copies |
| 14 | Automatic backup on every launch | At most one a day |
| 15 | Writing a backup fails (storage full) | Error shown, database untouched, no half file left (write .tmp, then rename) |
| 16 | Restored ids clash with rows added later | Rows keep their ids; SQLite carries on above the highest one |
