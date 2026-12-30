///|
const MAX_INT64 : Int64 = 9_223_372_036_854_775_807L

///|
/// Standard lexicographical string comparison (code-point order, not shortlex),
/// ensuring cross-language deterministic sorting (e.g. "001" < "1").
fn compare_lex(a : String, b : String) -> Int32 {
  let ca = a.to_array()
  let cb = b.to_array()
  let la = ca.length()
  let lb = cb.length()
  let min_len = if la < lb { la } else { lb }
  let mut i = 0
  while i < min_len {
    let diff = ca[i].to_int() - cb[i].to_int()
    if diff != 0 {
      return if diff < 0 { -1 } else { 1 }
    }
    i += 1
  }
  if la < lb {
    -1
  } else if la > lb {
    1
  } else {
    0
  }
}

///|
/// Trim ASCII spaces/tabs/CR/LF and convert ASCII A-Z to a-z.
fn normalize_token(s : String) -> String {
  let chars = s.to_array()
  let len = chars.length()
  let mut start = 0
  while start < len {
    let c = chars[start]
    if c == ' ' || c == '\t' || c == '\r' || c == '\n' {
      start += 1
    } else {
      break
    }
  }
  let mut end = len
  while end > start {
    let c = chars[end - 1]
    if c == ' ' || c == '\t' || c == '\r' || c == '\n' {
      end -= 1
    } else {
      break
    }
  }
  let buf = StringBuilder()
  let mut i = start
  while i < end {
    let c = chars[i]
    let code = c.to_int()
    if code >= 65 && code <= 90 {
      buf.write_char(Int32::unsafe_to_char(code + 32))
    } else {
      buf.write_char(c)
    }
    i += 1
  }
  buf.to_string()
}

///|
/// Safe positive multiplication returning None on Int64 overflow.
fn safe_mul_pos(a : Int64, b : Int64) -> Int64? {
  if a == 0L || b == 0L {
    return Some(0L)
  }
  if a < 0L || b < 0L {
    return None
  }
  if a > MAX_INT64 / b {
    return None
  }
  Some(a * b)
}

///|
/// Safe positive addition returning None on Int64 overflow.
fn safe_add_pos(a : Int64, b : Int64) -> Int64? {
  if a < 0L || b < 0L {
    return None
  }
  if a > MAX_INT64 - b {
    return None
  }
  Some(a + b)
}

///|
/// Exact ceiling of rational (q + r / d) to a multiple of `step`,
/// where q >= 0, 0 <= r < d, d > 0, step > 0.
/// Completely avoids floating-point rounding and numerator*step overflow.
fn ceil_quot_rem_to_step(q : Int64, r : Int64, step : Int64) -> Int64? {
  let k = q / step
  let m = q % step
  let units = if m == 0L && r == 0L { k } else { k + 1L }
  safe_mul_pos(units, step)
}

///|
/// Compare exact actual_mg against rational vol_raw / divisor without overflow.
/// Returns: 1 if actual > vol, -1 if actual < vol, 0 if equal.
fn compare_actual_vs_vol(
  actual_mg : Int64,
  vol_raw : Int64,
  divisor : Int64,
) -> Int32 {
  let vol_q = vol_raw / divisor
  let vol_r = vol_raw % divisor
  if actual_mg > vol_q {
    1
  } else if actual_mg < vol_q {
    -1
  } else if vol_r > 0L {
    -1
  } else {
    0
  }
}

///|
fn parse_length_unit(raw : String) -> Result[LengthUnit, IssueCode] {
  let tok = normalize_token(raw)
  if tok == "" {
    Err(MissingUnit)
  } else if tok == "cm" || tok == "centimeter" || tok == "centimeters" {
    Ok(Cm)
  } else if tok == "in" || tok == "inch" || tok == "inches" {
    Ok(Inch)
  } else {
    Err(UnitMismatch)
  }
}

///|
fn parse_weight_unit(raw : String) -> Result[WeightUnit, IssueCode] {
  let tok = normalize_token(raw)
  if tok == "" {
    Err(MissingUnit)
  } else if tok == "kg" || tok == "kilogram" || tok == "kilograms" {
    Ok(Kg)
  } else if tok == "lb" || tok == "lbs" || tok == "pound" || tok == "pounds" {
    Ok(Lb)
  } else {
    Err(UnitMismatch)
  }
}

///|
/// Validate contract tariff rule parameters.
pub fn validate_tariff_rule(rule : TariffRule) -> Array[AuditIssue] {
  let issues : Array[AuditIssue] = []
  if rule.volumetric_divisor <= 0L {
    issues.push({
      code: InvalidDivisor,
      entity_id: "TARIFF_RULE",
      source_rows: [],
      detail: "Volumetric divisor must be positive; got " +
      rule.volumetric_divisor.to_string(),
    })
  }
  if rule.rounding_step_mg <= 0L {
    issues.push({
      code: InvalidRoundingStep,
      entity_id: "TARIFF_RULE",
      source_rows: [],
      detail: "Rounding step (mg) must be positive; got " +
      rule.rounding_step_mg.to_string(),
    })
  }
  issues
}

///|
/// Compute exact volumetric and chargeable weight for a single parcel.
/// Fail-closed: any missing or invalid dimension, weight, unit, or rule stops calculation.
pub fn evaluate_piece_weight(
  rule : TariffRule,
  parcel : ParcelInput,
) -> Result[PieceWeightResult, Array[AuditIssue]] {
  let issues : Array[AuditIssue] = []
  let rule_issues = validate_tariff_rule(rule)
  for ri in rule_issues {
    issues.push({
      code: ri.code,
      entity_id: parcel.shipment_id,
      source_rows: [parcel.source_row],
      detail: ri.detail,
    })
  }

  // Validate units strictly against contract rule (no silent conversion)
  match parse_length_unit(parcel.length_unit_raw) {
    Ok(lu) =>
      if lu != rule.length_unit {
        issues.push({
          code: UnitMismatch,
          entity_id: parcel.shipment_id,
          source_rows: [parcel.source_row],
          detail: "Parcel length unit '" +
          parcel.length_unit_raw +
          "' does not match contract unit " +
          rule.length_unit.label(),
        })
      }
    Err(code) =>
      issues.push({
        code,
        entity_id: parcel.shipment_id,
        source_rows: [parcel.source_row],
        detail: "Invalid or missing length unit: '" +
        parcel.length_unit_raw +
        "'",
      })
  }

  match parse_weight_unit(parcel.weight_unit_raw) {
    Ok(wu) =>
      if wu != rule.weight_unit {
        issues.push({
          code: UnitMismatch,
          entity_id: parcel.shipment_id,
          source_rows: [parcel.source_row],
          detail: "Parcel weight unit '" +
          parcel.weight_unit_raw +
          "' does not match contract unit " +
          rule.weight_unit.label(),
        })
      }
    Err(code) =>
      issues.push({
        code,
        entity_id: parcel.shipment_id,
        source_rows: [parcel.source_row],
        detail: "Invalid or missing weight unit: '" +
        parcel.weight_unit_raw +
        "'",
      })
  }

  let l_val = match parcel.length_centi {
    None => {
      issues.push({
        code: MissingDimension,
        entity_id: parcel.shipment_id,
        source_rows: [parcel.source_row],
        detail: "Missing length for parcel '" + parcel.parcel_id + "'",
      })
      0L
    }
    Some(v) => {
      if v <= 0L {
        issues.push({
          code: NonPositiveDimension,
          entity_id: parcel.shipment_id,
          source_rows: [parcel.source_row],
          detail: "Length must be positive for parcel '" +
          parcel.parcel_id +
          "'",
        })
      }
      v
    }
  }

  let w_val = match parcel.width_centi {
    None => {
      issues.push({
        code: MissingDimension,
        entity_id: parcel.shipment_id,
        source_rows: [parcel.source_row],
        detail: "Missing width for parcel '" + parcel.parcel_id + "'",
      })
      0L
    }
    Some(v) => {
      if v <= 0L {
        issues.push({
          code: NonPositiveDimension,
          entity_id: parcel.shipment_id,
          source_rows: [parcel.source_row],
          detail: "Width must be positive for parcel '" + parcel.parcel_id + "'",
        })
      }
      v
    }
  }

  let h_val = match parcel.height_centi {
    None => {
      issues.push({
        code: MissingDimension,
        entity_id: parcel.shipment_id,
        source_rows: [parcel.source_row],
        detail: "Missing height for parcel '" + parcel.parcel_id + "'",
      })
      0L
    }
    Some(v) => {
      if v <= 0L {
        issues.push({
          code: NonPositiveDimension,
          entity_id: parcel.shipment_id,
          source_rows: [parcel.source_row],
          detail: "Height must be positive for parcel '" +
          parcel.parcel_id +
          "'",
        })
      }
      v
    }
  }

  let act_val = match parcel.actual_mg {
    None => {
      issues.push({
        code: MissingWeight,
        entity_id: parcel.shipment_id,
        source_rows: [parcel.source_row],
        detail: "Missing actual weight for parcel '" + parcel.parcel_id + "'",
      })
      0L
    }
    Some(v) => {
      if v <= 0L {
        issues.push({
          code: NonPositiveWeight,
          entity_id: parcel.shipment_id,
          source_rows: [parcel.source_row],
          detail: "Actual weight must be positive for parcel '" +
          parcel.parcel_id +
          "'",
        })
      }
      v
    }
  }

  if issues.length() > 0 {
    return Err(issues)
  }

  let vol_raw = match safe_mul_pos(l_val, w_val) {
    None => {
      issues.push({
        code: ArithmeticOverflow,
        entity_id: parcel.shipment_id,
        source_rows: [parcel.source_row],
        detail: "Dimension product overflow for parcel '" +
        parcel.parcel_id +
        "'",
      })
      return Err(issues)
    }
    Some(lw) =>
      match safe_mul_pos(lw, h_val) {
        None => {
          issues.push({
            code: ArithmeticOverflow,
            entity_id: parcel.shipment_id,
            source_rows: [parcel.source_row],
            detail: "Volume overflow for parcel '" + parcel.parcel_id + "'",
          })
          return Err(issues)
        }
        Some(v) => v
      }
  }

  let divisor = rule.volumetric_divisor
  let step = rule.rounding_step_mg
  let vol_q = vol_raw / divisor
  let vol_r = vol_raw % divisor

  let cmp = compare_actual_vs_vol(act_val, vol_raw, divisor)
  let basis = if cmp > 0 {
    Actual
  } else if cmp < 0 {
    Volumetric
  } else {
    Equal
  }

  let chargeable_opt = if cmp >= 0 {
    ceil_quot_rem_to_step(act_val, 0L, step)
  } else {
    ceil_quot_rem_to_step(vol_q, vol_r, step)
  }

  match chargeable_opt {
    None => {
      issues.push({
        code: ArithmeticOverflow,
        entity_id: parcel.shipment_id,
        source_rows: [parcel.source_row],
        detail: "Chargeable weight rounding overflow for parcel '" +
        parcel.parcel_id +
        "'",
      })
      Err(issues)
    }
    Some(chargeable_mg) =>
      Ok({
        source_row: parcel.source_row,
        parcel_id: parcel.parcel_id,
        actual_mg: act_val,
        volumetric_raw: vol_raw,
        volumetric_mg_floor: vol_q,
        volumetric_rem: vol_r,
        divisor,
        basis,
        chargeable_mg,
      })
  }
}

///|
/// Audit shipments grouped by exact string `shipment_id`.
/// Produces deterministic output regardless of input row order and explicitly compares
/// per-piece sum against consolidated shipment rounding.
pub fn audit_shipments(
  rule : TariffRule,
  parcels : Array[ParcelInput],
) -> Array[ShipmentWeightReport] {
  let grouped : Map[String, Array[ParcelInput]] = Map([])
  let shipment_ids : Array[String] = []
  for p in parcels {
    match grouped.get(p.shipment_id) {
      Some(arr) => arr.push(p)
      None => {
        grouped.set(p.shipment_id, [p])
        shipment_ids.push(p.shipment_id)
      }
    }
  }
  shipment_ids.sort_by(compare_lex)

  let reports : Array[ShipmentWeightReport] = []
  for sid in shipment_ids {
    let raw_list = match grouped.get(sid) {
      Some(arr) => arr
      None => []
    }
    // Sort deterministically by (parcel_id, source_row)
    let list = raw_list.copy()
    list.sort_by(fn(a, b) {
      let c = compare_lex(a.parcel_id, b.parcel_id)
      if c != 0 {
        c
      } else {
        a.source_row.compare(b.source_row)
      }
    })

    let pieces : Array[PieceWeightResult] = []
    let issues : Array[AuditIssue] = []

    for p in list {
      match evaluate_piece_weight(rule, p) {
        Ok(res) => pieces.push(res)
        Err(errs) =>
          for e in errs {
            issues.push(e)
          }
      }
    }

    if issues.length() > 0 || pieces.length() == 0 {
      reports.push({
        shipment_id: sid,
        status: Blocked,
        pieces,
        chargeable_mg: None,
        per_piece_total_mg: None,
        consolidated_actual_mg: None,
        consolidated_volumetric_mg_floor: None,
        consolidated_volumetric_rem: None,
        consolidated_chargeable_mg: None,
        consolidation_gap_mg: None,
        issues,
      })
      continue
    }

    let mut per_piece_sum = 0L
    let mut total_actual = 0L
    let mut total_vol_raw = 0L
    let mut overflowed = false

    for pc in pieces {
      match safe_add_pos(per_piece_sum, pc.chargeable_mg) {
        Some(v) => per_piece_sum = v
        None => overflowed = true
      }
      match safe_add_pos(total_actual, pc.actual_mg) {
        Some(v) => total_actual = v
        None => overflowed = true
      }
      match safe_add_pos(total_vol_raw, pc.volumetric_raw) {
        Some(v) => total_vol_raw = v
        None => overflowed = true
      }
    }

    if overflowed {
      issues.push({
        code: ArithmeticOverflow,
        entity_id: sid,
        source_rows: [],
        detail: "Shipment aggregate weight overflow",
      })
      reports.push({
        shipment_id: sid,
        status: Blocked,
        pieces,
        chargeable_mg: None,
        per_piece_total_mg: None,
        consolidated_actual_mg: None,
        consolidated_volumetric_mg_floor: None,
        consolidated_volumetric_rem: None,
        consolidated_chargeable_mg: None,
        consolidation_gap_mg: None,
        issues,
      })
      continue
    }

    let divisor = rule.volumetric_divisor
    let step = rule.rounding_step_mg
    let cons_vol_q = total_vol_raw / divisor
    let cons_vol_r = total_vol_raw % divisor
    let cons_cmp = compare_actual_vs_vol(total_actual, total_vol_raw, divisor)
    let cons_chargeable_opt = if cons_cmp >= 0 {
      ceil_quot_rem_to_step(total_actual, 0L, step)
    } else {
      ceil_quot_rem_to_step(cons_vol_q, cons_vol_r, step)
    }

    match cons_chargeable_opt {
      None => {
        issues.push({
          code: ArithmeticOverflow,
          entity_id: sid,
          source_rows: [],
          detail: "Consolidated chargeable weight overflow",
        })
        reports.push({
          shipment_id: sid,
          status: Blocked,
          pieces,
          chargeable_mg: None,
          per_piece_total_mg: None,
          consolidated_actual_mg: None,
          consolidated_volumetric_mg_floor: None,
          consolidated_volumetric_rem: None,
          consolidated_chargeable_mg: None,
          consolidation_gap_mg: None,
          issues,
        })
      }
      Some(cons_chargeable) => {
        let authoritative = if rule.per_piece_mode {
          per_piece_sum
        } else {
          cons_chargeable
        }
        reports.push({
          shipment_id: sid,
          status: Matched,
          pieces,
          chargeable_mg: Some(authoritative),
          per_piece_total_mg: Some(per_piece_sum),
          consolidated_actual_mg: Some(total_actual),
          consolidated_volumetric_mg_floor: Some(cons_vol_q),
          consolidated_volumetric_rem: Some(cons_vol_r),
          consolidated_chargeable_mg: Some(cons_chargeable),
          consolidation_gap_mg: Some(per_piece_sum - cons_chargeable),
          issues: [],
        })
      }
    }
  }
  reports
}

///|
/// Format micro-weight (1 kg = 1_000_000) as a clean decimal string without trailing noise
/// or Int64 minimum overflow.
/// Example: 12_000_000L => "12", 8_500_000L => "8.5", MIN_INT64 => "-9223372036854.775808".
pub fn format_mg_as_kg(mg : Int64) -> String {
  let neg = mg < 0L
  let q = mg / 1_000_000L
  let r = mg % 1_000_000L
  let whole = if q < 0L { -q } else { q }
  let frac = if r < 0L { -r } else { r }
  let sign = if neg { "-" } else { "" }
  if frac == 0L {
    return sign + whole.to_string()
  }
  // Pad frac to 6 digits and strip trailing zeros
  let raw = frac.to_string()
  let pad = 6 - raw.length()
  let buf = StringBuilder()
  let mut p = 0
  while p < pad {
    buf.write_char('0')
    p += 1
  }
  buf.write_string(raw)
  let digits = buf.to_string().to_array()
  let mut end = digits.length()
  while end > 0 && digits[end - 1] == '0' {
    end -= 1
  }
  let out = StringBuilder()
  out.write_string(sign)
  out.write_string(whole.to_string())
  out.write_char('.')
  let mut i = 0
  while i < end {
    out.write_char(digits[i])
    i += 1
  }
  out.to_string()
}
