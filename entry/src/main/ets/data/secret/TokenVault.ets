import { util } from '@kit.ArkTS';
import { asset } from '@kit.AssetStoreKit';
import { BusinessError } from '@kit.BasicServicesKit';

const ASSET_NOT_FOUND = 24000002;

export class TokenVault {
  private alias(userId: string): asset.AssetMap {
    const attributes: asset.AssetMap = new Map();
    attributes.set(asset.Tag.ALIAS, new util.TextEncoder().encodeInto(`taskreminder_refresh_${userId}`));
    return attributes;
  }

  async saveRefreshToken(userId: string, refreshToken: string): Promise<void> {
    const attributes = this.alias(userId);
    attributes.set(asset.Tag.SECRET, new util.TextEncoder().encodeInto(refreshToken));
    attributes.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_FIRST_UNLOCKED);
    attributes.set(asset.Tag.CONFLICT_RESOLUTION, asset.ConflictResolution.OVERWRITE);
    await asset.add(attributes);
  }

  async getRefreshToken(userId: string): Promise<string | null> {
    const query = this.alias(userId);
    query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
    try {
      const results = await asset.query(query);
      const secret = results[0]?.get(asset.Tag.SECRET);
      return secret instanceof Uint8Array ? util.TextDecoder.create('utf-8').decodeToString(secret) : null;
    } catch (error) {
      if ((error as BusinessError).code === ASSET_NOT_FOUND) {
        return null;
      }
      throw error as Error;
    }
  }

  async deleteRefreshToken(userId: string): Promise<void> {
    try {
      await asset.remove(this.alias(userId));
    } catch (error) {
      if ((error as BusinessError).code !== ASSET_NOT_FOUND) {
        throw error as Error;
      }
    }
  }
}
