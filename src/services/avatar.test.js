import { validateAvatar, MAX_AVATAR_BYTES } from './avatar';

jest.mock('../supabaseClient', () => ({ supabase: {} }));

test('supports common web image formats', () => {
  ['image/jpeg','image/png','image/webp'].forEach(type => expect(() => validateAvatar({ type, size: 1024 })).not.toThrow());
});
test('rejects SVG and non-image uploads', () => {
  expect(() => validateAvatar({ type: 'image/svg+xml', size: 100 })).toThrow();
  expect(() => validateAvatar({ type: 'application/pdf', size: 100 })).toThrow();
});
test('enforces size limits', () => {
  expect(() => validateAvatar({ type: 'image/png', size: MAX_AVATAR_BYTES + 1 })).toThrow();
  expect(() => validateAvatar({ type: 'image/png', size: 0 })).toThrow();
});
