-- Hides the real purchase buttons again (see db/2026-12-04-purchases-switch.sql). Purchases already made stay valid.
delete from private.app_settings where key='purchases';
select 'Purchase buttons: '||case when private.purchases_on() then 'ON' else 'OFF' end as result;
