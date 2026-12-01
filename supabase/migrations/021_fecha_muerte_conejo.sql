-- Migracion 021 - Fecha de muerte del conejo
-- ADITIVA. No modifica datos existentes.
-- Requiere el uso de la tabla conejo existente (NO crea tablas nuevas).

-- 1. Fecha de muerte (nullable): se registra cuando el estado pasa a 'Muerto'.
alter table public.conejo
  add column if not exists fecha_muerte date;

notify pgrst, 'reload schema';
