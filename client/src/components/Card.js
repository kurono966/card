import React from 'react';
import { useDrag } from 'react-dnd';

const ItemTypes = {
  CARD: 'card',
};

const Card = ({
  id, name, manaCost, imageUrl, effect, description, attack, defense,
  onCardAction, isPlayed, isTapped, isAttacking,
  isSelectedAttacker, isSelectedBlocker, isSelectedTarget, isTempSelectedBlocker,
  isTargetableForEffect, // 新しいプロパティ
  isDamaged, // ★★★ 追加 ★★★
  abilities = [] // Default to empty array
}) => {
  const [{ isDragging }, drag] = useDrag(() => ({
    type: ItemTypes.CARD,
    item: { id, name, manaCost, imageUrl, effect, description, attack, defense, abilities },
    collect: (monitor) => ({
      isDragging: !!monitor.isDragging(),
    }),
  }));

  const handleMouseEnter = () => {
    if (onCardAction) onCardAction({ id, name, manaCost, imageUrl, effect, description, attack, defense, abilities }, 'hover');
  };

  const handleMouseLeave = () => {
    if (onCardAction) onCardAction(null, 'leave');
  };

  const handleClick = () => {
    if (onCardAction) onCardAction({ id, name, manaCost, imageUrl, effect, description, attack, defense, abilities }, 'click');
  };

  const getAbilityIcon = (ability) => {
    switch (ability) {
      case 'flying': return '🦅';
      case 'firstStrike': return '⚡';
      case 'reach': return '🏹';
      default: return null;
    }
  };

  const borderColor = isTargetableForEffect ? '#00ff00' : // ターゲット可能なカードは緑色
    isSelectedTarget ? '#ff5555' :      // ブロック対象の攻撃クリーチャー
      (isTempSelectedBlocker && isSelectedTarget) ? '#50fa7b' : // 仮選択中のブロッカー (緑) - 攻撃対象が選択されている場合のみ
        isSelectedAttacker ? '#f1fa8c' :  // 攻撃選択中の自分のクリーチャー
          isSelectedBlocker ? '#50fa7b' :   // ブロック選択中の自分のクリーチャー
            isAttacking ? '#ffb86c' :         // 攻撃中のクリーチャー
              isDamaged ? '#ff0000' : // ★★★ 追加: ダメージを受けたカードは赤色 ★★★
                '#f8f8f2';

  return (
    <div
      ref={isPlayed ? null : drag} // フィールドのカードはドラッグ不可
      style={{
        opacity: isDragging ? 0.5 : 1,
        width: isTapped ? '7.5vw' : '5vw',
        height: isTapped ? '5vw' : '7.5vw',
        minWidth: isTapped ? '60px' : '40px',
        minHeight: isTapped ? '40px' : '60px',
        border: `3px solid ${borderColor}`,
        borderRadius: '5px',
        display: 'flex',
        flexDirection: 'column',
        justifyContent: 'space-between',
        alignItems: 'center',
        margin: '0.2vw',
        backgroundColor: imageUrl ? 'transparent' : '#6272a4',
        cursor: isPlayed ? 'pointer' : 'grab',
        padding: '2px',
        boxSizing: 'border-box',
        fontSize: '0.7vw',
        backgroundImage: imageUrl ? `url(${imageUrl})` : 'none',
        backgroundSize: 'cover',
        backgroundPosition: 'center',
        color: '#f8f8f2',
        textShadow: '1px 1px 2px rgba(0,0,0,0.9)',
        boxShadow: `3px 3px 8px rgba(0,0,0,0.6), 0 0 10px ${borderColor}`,
      }}
      onMouseEnter={handleMouseEnter}
      onMouseLeave={handleMouseLeave}
      onClick={handleClick}
    >
      <div style={{ fontSize: '0.8em', alignSelf: 'flex-start', backgroundColor: 'rgba(0,0,0,0.5)', padding: '0 2px', borderRadius: '3px' }}>Cost: {manaCost}</div>
      <div style={{ fontSize: '0.8em', fontWeight: 'bold', textAlign: 'center', lineHeight: '1.1', backgroundColor: 'rgba(0,0,0,0.5)', width: '100%' }}>{name}</div>

      {/* Ability Icons */}
      <div style={{ display: 'flex', gap: '2px', fontSize: '1em' }}>
        {abilities && abilities.map(ability => (
          <span key={ability} title={ability}>{getAbilityIcon(ability)}</span>
        ))}
      </div>

      <div style={{ display: 'flex', justifyContent: 'space-between', width: '100%', padding: '0 5px', boxSizing: 'border-box', backgroundColor: 'rgba(0,0,0,0.5)', borderRadius: '3px' }}>
        <span style={{ fontSize: '1.2em', fontWeight: 'bold', color: '#ff5555' }}>⚔️{attack}</span>
        <span style={{ fontSize: '1.2em', fontWeight: 'bold', color: '#50fa7b' }}>🛡️{defense}</span>
      </div>
    </div>
  );
};

export default Card;