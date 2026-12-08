// Datos públicos del proyecto de Supabase. La anon key es pública por diseño:
// la seguridad la dan las reglas RLS (cada usuario solo ve sus filas).
const supabaseUrl = String.fromEnvironment('SUPABASE_URL',
    defaultValue: 'https://gvlzrdydgcbsitlcznmh.supabase.co');
const supabaseAnonKey = String.fromEnvironment('SUPABASE_ANON_KEY',
    defaultValue:
        'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6Imd2bHpyZHlkZ2Nic2l0bGN6bm1oIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTY3NTQ2ODAsImV4cCI6MjExMjMzMDY4MH0.3zLrhQWOILOoIY7QqBwFFYxEMf4YWx3uZiSOjvRUvV0');

const widgetAndroidName = 'com.adonis.mis_pendientes.TodayWidget';
