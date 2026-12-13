use syn::{BinOp, Lit};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(super) enum Numeric {
    Signed(u32),
    Unsigned(u32),
    Float(u32),
}

#[derive(Clone, Copy, Debug)]
pub(super) enum Number {
    Signed(i128),
    Unsigned(u128),
    Float(f64),
}

impl Numeric {
    pub(super) fn named(name: &str) -> Option<Self> {
        if name == "isize" {
            return Some(Self::Signed(isize::BITS));
        }
        if name == "usize" {
            return Some(Self::Unsigned(usize::BITS));
        }
        let width = name.get(1..)?.parse().ok()?;
        match (name.as_bytes().first()?, width) {
            (b'i', 8 | 16 | 32 | 64 | 128) => Some(Self::Signed(width)),
            (b'u', 8 | 16 | 32 | 64 | 128) => Some(Self::Unsigned(width)),
            (b'f', 32 | 64) => Some(Self::Float(width)),
            _ => None,
        }
    }

    fn width(self) -> u32 {
        match self {
            Self::Signed(width) | Self::Unsigned(width) | Self::Float(width) => width,
        }
    }

    fn mask(self) -> u128 {
        u128::MAX >> (128 - self.width())
    }

    fn signed_bounds(self) -> (i128, i128) {
        let max = i128::MAX >> (128 - self.width());
        (-max - 1, max)
    }

    pub(super) fn limit(self, name: &str) -> Option<Number> {
        match (self, name) {
            (Self::Signed(_), "MIN") => Some(Number::Signed(self.signed_bounds().0)),
            (Self::Signed(_), "MAX") => Some(Number::Signed(self.signed_bounds().1)),
            (Self::Unsigned(_), "MIN") => Some(Number::Unsigned(0)),
            (Self::Unsigned(_), "MAX") => Some(Number::Unsigned(self.mask())),
            _ => None,
        }
    }

    fn checked(self, value: Number) -> Option<Number> {
        match (self, value) {
            (Self::Signed(_), Number::Signed(value)) => {
                let (min, max) = self.signed_bounds();
                (min..=max).contains(&value).then_some(Number::Signed(value))
            }
            (Self::Unsigned(_), Number::Unsigned(value)) => (value <= self.mask()).then_some(Number::Unsigned(value)),
            (Self::Float(32), Number::Float(value)) if (value as f32).is_finite() => {
                Some(Number::Float(value as f32 as f64))
            }
            (Self::Float(64), Number::Float(value)) if value.is_finite() => Some(Number::Float(value)),
            _ => None,
        }
    }

    pub(super) fn literal(self, lit: &Lit, negative: bool) -> Option<Number> {
        let number = match (self, lit) {
            (Self::Signed(_), Lit::Int(lit)) => {
                let magnitude: u128 = lit.base10_parse().ok()?;
                if negative && magnitude == 1_u128 << 127 {
                    Number::Signed(i128::MIN)
                } else {
                    let value = i128::try_from(magnitude).ok()?;
                    Number::Signed(if negative { -value } else { value })
                }
            }
            (Self::Unsigned(_), Lit::Int(lit)) if !negative => Number::Unsigned(lit.base10_parse().ok()?),
            (Self::Float(width), Lit::Float(lit)) => {
                let value =
                    if width == 32 { lit.base10_parse::<f32>().ok()? as f64 } else { lit.base10_parse().ok()? };
                Number::Float(if negative { -value } else { value })
            }
            _ => return None,
        };
        self.checked(number)
    }

    pub(super) fn negate(self, value: Number) -> Option<Number> {
        self.checked(match value {
            Number::Signed(n) => Number::Signed(n.checked_neg()?),
            Number::Float(n) => Number::Float(-n),
            Number::Unsigned(_) => return None,
        })
    }

    fn integer_bits(self, bits: u128) -> Number {
        let bits = bits & self.mask();
        match self {
            Self::Unsigned(_) => Number::Unsigned(bits),
            Self::Signed(width) => {
                let offset = 128 - width;
                Number::Signed(((bits << offset) as i128) >> offset)
            }
            _ => unreachable!(),
        }
    }

    pub(super) fn cast(self, value: Number) -> Option<Number> {
        let value = match (self, value) {
            (Self::Float(width), number) => {
                let value = match (width, number) {
                    (32, Number::Signed(n)) => n as f32 as f64,
                    (32, Number::Unsigned(n)) => n as f32 as f64,
                    (_, Number::Signed(n)) => n as f64,
                    (_, Number::Unsigned(n)) => n as f64,
                    (_, Number::Float(n)) => n,
                };
                Number::Float(value)
            }
            (Self::Signed(_), Number::Float(value)) => {
                let (min, max) = self.signed_bounds();
                Number::Signed((value as i128).clamp(min, max))
            }
            (Self::Unsigned(_), Number::Float(value)) => Number::Unsigned((value as u128).min(self.mask())),
            (_, Number::Signed(value)) => self.integer_bits(value as u128),
            (_, Number::Unsigned(value)) => self.integer_bits(value),
        };
        self.checked(value)
    }

    pub(super) fn binary(self, op: &BinOp, left: Number, right: Number) -> Option<Number> {
        macro_rules! integer {
            ($a:expr, $b:expr) => {
                match op {
                    BinOp::Add(_) => $a.checked_add($b),
                    BinOp::Sub(_) => $a.checked_sub($b),
                    BinOp::Mul(_) => $a.checked_mul($b),
                    BinOp::Div(_) => $a.checked_div($b),
                    BinOp::Rem(_) => $a.checked_rem($b),
                    _ => None,
                }
            };
        }
        macro_rules! float {
            ($a:expr, $b:expr) => {
                match op {
                    BinOp::Add(_) => $a + $b,
                    BinOp::Sub(_) => $a - $b,
                    BinOp::Mul(_) => $a * $b,
                    BinOp::Div(_) => $a / $b,
                    BinOp::Rem(_) => $a % $b,
                    _ => return None,
                }
            };
        }
        if matches!(op, BinOp::Shl(_) | BinOp::Shr(_)) {
            let shift = right.as_u128().and_then(|n| u32::try_from(n).ok())?;
            if shift >= self.width() {
                return None;
            }
            return match (left, op) {
                (Number::Signed(n), BinOp::Shr(_)) => Some(Number::Signed(n >> shift)),
                (Number::Unsigned(n), BinOp::Shr(_)) => Some(Number::Unsigned(n >> shift)),
                (Number::Signed(n), _) => Some(self.integer_bits((n as u128) << shift)),
                (Number::Unsigned(n), _) => Some(self.integer_bits(n << shift)),
                _ => None,
            };
        }
        let value = match (left, right) {
            (Number::Signed(a), Number::Signed(b)) => {
                if a == self.signed_bounds().0 && b == -1 && matches!(op, BinOp::Div(_) | BinOp::Rem(_)) {
                    return None;
                }
                Number::Signed(integer!(a, b)?)
            }
            (Number::Unsigned(a), Number::Unsigned(b)) => Number::Unsigned(integer!(a, b)?),
            (Number::Float(a), Number::Float(b)) => {
                Number::Float(if self == Self::Float(32) { float!(a as f32, b as f32) as f64 } else { float!(a, b) })
            }
            _ => return None,
        };
        self.checked(value)
    }
}

impl Number {
    pub(super) fn as_u128(self) -> Option<u128> {
        match self {
            Self::Signed(n) => u128::try_from(n).ok(),
            Self::Unsigned(n) => Some(n),
            Self::Float(_) => None,
        }
    }
}
