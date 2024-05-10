import { Link } from 'react-router-dom';
import { useGetTitleListQuery } from '../components/services/GetTitleList';
import { TitleListInterface} from '../components/interface/TitleListInterface';

export const HomePage: React.FC = () => {
  
  const { data = { titles: [] } } = useGetTitleListQuery(undefined) as {data: TitleListInterface};
  const titleList = data.titles;

  return (
    <div className="Carousel-Recommendations">
      {titleList.map(({ imagetitle,type_of_work,  title}, index) => (
        <Link to={`/title/${'#'}/`} className="title-Recomendation_link" key={index}>
          <div className="titleCard">
            <img src={imagetitle} alt="Обложка манги" className="titleImage" />
            <div className='titleinfo'>
              <p className="titleType">{type_of_work}</p>
        
            </div>
            <h4 className="titleName">{title}</h4>
          </div>
        </Link>
      ))}
    </div>
  );
}
