/// Speichert die persönlichen Trainingsregeln je Athlet.
///
/// Die Regeln liegen als ein versioniertes JSON-Dokument in `app_state`:
/// Sie sind Einstellungen dieser Installation wie Layout oder Gleitstufe,
/// kein Messwert und kein Plan-Eintrag, und brauchen deshalb keine eigene
/// Tabelle und keine Schema-Migration.
library;

import '../intelligence/personal_rules/personal_training_rules.dart';
import 'giulia_database.dart';

String personalRulesStateKey(String athleteId) =>
    'profile.$athleteId.training_rules';

class PersonalTrainingRuleRepository {
  const PersonalTrainingRuleRepository(this.database);

  final GiuliaDatabase database;

  PersonalRuleSet rulesOf(String athleteId) {
    final rows = database.raw.select(
      'SELECT value FROM app_state WHERE key = ?',
      [personalRulesStateKey(athleteId)],
    );
    return PersonalRuleSet.decode(
      rows.isEmpty ? null : rows.first['value'] as String,
    );
  }

  void save(String athleteId, PersonalRuleSet rules, {required int nowUtcUs}) {
    final key = personalRulesStateKey(athleteId);
    if (rules.rules.isEmpty &&
        rules.volume.isDefault &&
        rules.recovery.isDefault) {
      database.raw.execute('DELETE FROM app_state WHERE key = ?', [key]);
      return;
    }
    database.raw.execute(
      '''INSERT INTO app_state(key, value, updated_at_utc_us) VALUES (?, ?, ?)
         ON CONFLICT(key) DO UPDATE SET value = excluded.value,
                                        updated_at_utc_us = excluded.updated_at_utc_us''',
      [key, rules.encode(), nowUtcUs],
    );
  }
}
