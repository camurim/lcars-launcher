import 'dart:convert';

/// Configuração de um painel de contagem regressiva serializada em `metricKey` (`countdown:{...}`).
class CountdownConfig {
  final DateTime startDate;
  final DateTime targetDate;

  const CountdownConfig({
    required this.startDate,
    required this.targetDate,
  });

  static String _fmtDate(DateTime d) {
    final y = d.year.toString().padLeft(4, '0');
    final m = d.month.toString().padLeft(2, '0');
    final day = d.day.toString().padLeft(2, '0');
    return '$y-$m-$day';
  }

  String get startFormatted => _fmtDate(startDate);
  String get targetFormatted => _fmtDate(targetDate);

  String toMetricKey() {
    return 'countdown:${jsonEncode({
          'start': startFormatted,
          'target': targetFormatted,
        })}';
  }

  static CountdownConfig? tryParseMetricKey(String? metricKey) {
    if (metricKey == null || !metricKey.startsWith('countdown:')) return null;
    try {
      final map =
          jsonDecode(metricKey.substring('countdown:'.length)) as Map<String, dynamic>;
      final start = DateTime.tryParse(map['start'] as String? ?? '');
      final target = DateTime.tryParse(map['target'] as String? ?? '');
      if (start == null || target == null) return null;
      return CountdownConfig(
        startDate: DateTime(start.year, start.month, start.day),
        targetDate: DateTime(target.year, target.month, target.day),
      );
    } catch (_) {
      return null;
    }
  }
}

class CountdownEvaluation {
  final double progress; // 0.0 a 1.0
  final int years;
  final int months;
  final int days;
  final int totalDaysRemaining;
  final bool isToday;
  final bool isPast;

  const CountdownEvaluation({
    required this.progress,
    required this.years,
    required this.months,
    required this.days,
    required this.totalDaysRemaining,
    required this.isToday,
    required this.isPast,
  });
}

CountdownEvaluation evaluateCountdown(CountdownConfig config, DateTime now) {
  final today = DateTime(now.year, now.month, now.day);
  final start =
      DateTime(config.startDate.year, config.startDate.month, config.startDate.day);
  final target =
      DateTime(config.targetDate.year, config.targetDate.month, config.targetDate.day);

  final totalSpanDays = target.difference(start).inDays;
  final elapsedDays = today.difference(start).inDays;
  final remainingDays = target.difference(today).inDays;

  final double progress;
  if (remainingDays <= 0) {
    progress = 1.0;
  } else if (totalSpanDays <= 0) {
    progress = 0.0;
  } else {
    progress = (elapsedDays / totalSpanDays).clamp(0.0, 1.0);
  }

  if (remainingDays == 0) {
    return const CountdownEvaluation(
      progress: 1.0,
      years: 0,
      months: 0,
      days: 0,
      totalDaysRemaining: 0,
      isToday: true,
      isPast: false,
    );
  }

  if (remainingDays < 0) {
    return CountdownEvaluation(
      progress: 1.0,
      years: 0,
      months: 0,
      days: 0,
      totalDaysRemaining: remainingDays,
      isToday: false,
      isPast: true,
    );
  }

  // Diferença calendária exata em anos, meses e dias
  var years = target.year - today.year;
  var months = target.month - today.month;
  var days = target.day - today.day;

  if (days < 0) {
    final prevMonthLastDay = DateTime(target.year, target.month, 0).day;
    days += prevMonthLastDay;
    months -= 1;
  }
  if (months < 0) {
    months += 12;
    years -= 1;
  }

  return CountdownEvaluation(
    progress: progress,
    years: years,
    months: months,
    days: days,
    totalDaysRemaining: remainingDays,
    isToday: false,
    isPast: false,
  );
}

/// Formata o tempo restante por extenso em Português (`pt`), Inglês (`en`) ou Espanhol (`es`).
String formatCountdownText(CountdownEvaluation eval, String langCode) {
  final lang = langCode.toLowerCase();
  if (eval.isToday) {
    return switch (lang) {
      'pt' => 'HOJE!',
      'es' => '¡HOY!',
      _ => 'TODAY!',
    };
  }
  if (eval.isPast) {
    return switch (lang) {
      'pt' => 'CONCLUÍDO',
      'es' => 'COMPLETADO',
      _ => 'COMPLETED',
    };
  }

  String unit(int n, String ptS, String ptP, String esS, String esP, String enS, String enP) {
    return switch (lang) {
      'pt' => '$n ${n == 1 ? ptS : ptP}',
      'es' => '$n ${n == 1 ? esS : esP}',
      _ => '$n ${n == 1 ? enS : enP}',
    };
  }

  final parts = <String>[];
  if (eval.years > 0) {
    parts.add(unit(eval.years, 'ano', 'anos', 'año', 'años', 'year', 'years'));
  }
  if (eval.months > 0) {
    parts.add(unit(eval.months, 'mês', 'meses', 'mes', 'meses', 'month', 'months'));
  }
  if (eval.days > 0 || parts.isEmpty) {
    parts.add(unit(eval.days, 'dia', 'dias', 'día', 'días', 'day', 'days'));
  }

  final conj = switch (lang) {
    'pt' => ' e ',
    'es' => ' y ',
    _ => ' and ',
  };

  if (parts.length == 1) return parts.first;
  if (parts.length == 2) return '${parts[0]}$conj${parts[1]}';
  return '${parts[0]}, ${parts[1]}$conj${parts[2]}';
}
