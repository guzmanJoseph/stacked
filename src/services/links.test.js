import { route, origin } from './links';
const token = 'ab'.repeat(32);
const id = '00000000-1111-2222-3333-444444444444';
test('invitation parsing preserves a token without joining', () => {
  expect(route(origin + '/invite/' + token)).toEqual({
    kind: 'invite',
    value: token
  });
  expect(route(origin + '/join/' + id).value).toBe(id);
});
test('profile code only opens permitted paths', () => {
  expect(route(origin + '/player/' + id).kind).toBe('player');
  for (const link of ['javascript:alert(1)', origin + '/invite/abc', origin + '.evil.test/player/' + id, origin + '/player/' + id + '/more']) expect(route(link)).toBeNull();
});
test.each(['feed', 'friends', 'rankings', 'groups'])('social section %s', value => {
  expect(route(origin + '/social/' + value)).toEqual({
    kind: 'social',
    value
  });
});
