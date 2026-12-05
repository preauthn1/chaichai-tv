import 'package:chaichai_tv/features/settings/mihomo_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('subscription pull errors are readable and never leak the subscription path', () {
    const token = 'abcdef0123456789secret';
    final m = MihomoService.describeControllerError(503, {'message': 'Get "https://sub.example.invalid/api/v1/client/subscribe?token=$token": EOF'});
    expect(m, contains('连接被订阅服务器断开'));
    expect(m, contains('https://sub.example.invalid'));
    expect(m, isNot(contains(token)));
    expect(m, isNot(contains('subscribe')));
    expect(MihomoService.describeControllerError(503, {'message': 'Get "http://h.invalid/x": dial tcp: lookup h.invalid: no such host'}), startsWith('无法解析订阅域名'));
    expect(MihomoService.describeControllerError(503, {'message': 'Get "http://h.invalid/x": context deadline exceeded'}), startsWith('连接订阅服务器超时'));
    expect(MihomoService.describeControllerError(503, null), 'mihomo 返回 503');
    expect(MihomoService.describeControllerError(400, {'message': 'Selector update error: proxy not exist'}), 'Selector update error: proxy not exist');
  });
}
